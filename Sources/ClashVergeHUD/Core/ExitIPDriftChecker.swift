import Foundation
import Darwin
import Network

// MARK: - Dedicated Exit IP Drift Checker (Configurable, Zero Hardcoded IPs)

enum ProxyEndpointScheme: String, Equatable, Sendable {
    case http
    case socks5
}

struct ParsedProxyEndpoint: Equatable, Sendable {
    let scheme: ProxyEndpointScheme
    let host: String
    let port: UInt16

    var displayString: String {
        "\(scheme.rawValue)://\(host):\(port)"
    }
}

enum ExitIPDriftVerdict: Equatable, Sendable {
    case unconfigured
    case probeFailed
    case matched(ip: String)
    case drifted(expected: String, actual: String)

    var isDrifted: Bool {
        if case .drifted = self { return true }
        return false
    }
}

enum ExitIPDriftChecker {
    static let defaultProbeEndpoints: [URL] = [
        URL(string: "https://api.ipify.org")!,
        URL(string: "https://ifconfig.me/ip")!,
        URL(string: "https://icanhazip.com")!
    ]

    static let probeHostnames: Set<String> = Set(
        defaultProbeEndpoints.compactMap { $0.host?.lowercased() }
    )

    /// Parses user-configured proxy strings such as `http://127.0.0.1:17897`,
    /// `socks5://127.0.0.1:17897`, or bare `127.0.0.1:17897`.
    static func parseProxyEndpoint(_ raw: String) -> ParsedProxyEndpoint? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let normalized = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let comps = URLComponents(string: normalized),
              let rawScheme = comps.scheme?.lowercased(),
              let host = comps.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty,
              let portInt = comps.port,
              (1...65535).contains(portInt),
              comps.user == nil,
              comps.password == nil else {
            return nil
        }

        let scheme: ProxyEndpointScheme
        switch rawScheme {
        case "http", "https":
            scheme = .http
        case "socks5", "socks5h", "socks":
            scheme = .socks5
        default:
            return nil
        }

        return ParsedProxyEndpoint(scheme: scheme, host: host, port: UInt16(portInt))
    }

    /// Validates and canonicalizes an IPv4 or IPv6 literal via POSIX `inet_pton`/`inet_ntop`.
    /// Rejects empty text, HTML error pages, hostnames, or multi-line responses.
    static func normalizeValidIP(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 64,
              !trimmed.contains(where: { $0.isWhitespace || $0 == "/" }) else {
            return nil
        }

        var v4 = in_addr()
        if inet_pton(AF_INET, trimmed, &v4) == 1 {
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &v4, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else {
                return nil
            }
            return String(decoding: buf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }

        var v6 = in6_addr()
        if inet_pton(AF_INET6, trimmed, &v6) == 1 {
            var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &v6, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil else {
                return nil
            }
            return String(decoding: buf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }

        return nil
    }

    static func evaluate(expectedRaw: String, detectedRaw: String?) -> ExitIPDriftVerdict {
        guard let expected = normalizeValidIP(expectedRaw) else {
            return .unconfigured
        }
        guard let rawDetected = detectedRaw, let actual = normalizeValidIP(rawDetected) else {
            return .probeFailed
        }
        if actual == expected {
            return .matched(ip: actual)
        }
        return .drifted(expected: expected, actual: actual)
    }

    /// Queries lightweight plain-text IP echo endpoints through the configured local proxy.
    /// Returns a validated canonical IP string, or `nil` if all endpoints fail or time out.
    static func probeExitIP(
        proxy: ParsedProxyEndpoint,
        endpoints: [URL] = defaultProbeEndpoints,
        timeoutSeconds: TimeInterval = 5.0
    ) async -> String? {
        guard let nwPort = NWEndpoint.Port(rawValue: proxy.port) else { return nil }
        let nwEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(proxy.host), port: nwPort)
        let proxyConfig: ProxyConfiguration
        switch proxy.scheme {
        case .http:
            proxyConfig = ProxyConfiguration(httpCONNECTProxy: nwEndpoint)
        case .socks5:
            proxyConfig = ProxyConfiguration(socksv5Proxy: nwEndpoint)
        }

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.proxyConfigurations = [proxyConfig]
        sessionConfig.timeoutIntervalForRequest = timeoutSeconds
        sessionConfig.timeoutIntervalForResource = max(timeoutSeconds + 2.0, 6.0)
        sessionConfig.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        sessionConfig.urlCache = nil
        sessionConfig.httpCookieStorage = nil
        sessionConfig.httpShouldSetCookies = false
        sessionConfig.waitsForConnectivity = false

        let session = URLSession(configuration: sessionConfig)
        defer { session.invalidateAndCancel() }

        for url in endpoints {
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = timeoutSeconds
            req.setValue("ClashVergeHUD/1.0", forHTTPHeaderField: "User-Agent")
            req.setValue("text/plain", forHTTPHeaderField: "Accept")

            do {
                let (data, response) = try await session.data(for: req)
                guard let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode),
                      data.count <= 256,
                      let body = String(data: data, encoding: .utf8),
                      let validIP = normalizeValidIP(body) else {
                    continue
                }
                return validIP
            } catch {
                continue
            }
        }
        return nil
    }
}
