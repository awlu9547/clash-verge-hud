import Foundation
import Darwin

// MARK: - Mihomo REST API Models

struct MihomoConnectionsResponse: Decodable, Sendable {
    let downloadTotal: Int64?
    let uploadTotal: Int64?
    let connections: [MihomoConnection]?
}

struct MihomoConnection: Decodable, Sendable {
    let id: String
    let metadata: MihomoMetadata
    let upload: Int64?
    let download: Int64?
    let chains: [String]?
    let rule: String?
    let rulePayload: String?
}

struct MihomoMetadata: Decodable, Sendable {
    let network: String?
    let type: String?
    let destinationIP: String?
    let destinationPort: String?
    let inboundPort: String?
    let inboundName: String?
    let host: String?
    let process: String?
    let processPath: String?
    let sniffHost: String?
}

struct MihomoProxiesResponse: Decodable, Sendable {
    let proxies: [String: MihomoProxyEntry]?
}

struct MihomoProxyHistoryEntry: Decodable, Sendable, Equatable {
    let time: String?
    let delay: Int?

    init(time: String? = nil, delay: Int? = nil) {
        self.time = time
        self.delay = delay
    }
}

struct MihomoProxyEntry: Decodable, Sendable, Equatable {
    let name: String?
    let type: String?
    let now: String?
    let all: [String]?
    let history: [MihomoProxyHistoryEntry]?

    init(
        name: String? = nil,
        type: String? = nil,
        now: String? = nil,
        all: [String]? = nil,
        history: [MihomoProxyHistoryEntry]? = nil
    ) {
        self.name = name
        self.type = type
        self.now = now
        self.all = all
        self.history = history
    }

    var latestValidDelayMs: Int? {
        guard let last = history?.last?.delay, last > 0 else { return nil }
        return last
    }
}

struct MihomoProxyDelayResponse: Decodable, Sendable {
    let delay: Int?
    let message: String?
}

struct MihomoRuleProvidersResponse: Decodable, Sendable {
    let providers: [String: MihomoRuleProvider]?
}

struct MihomoRuleProvider: Decodable, Sendable, Equatable {
    let name: String?
    let type: String?
    let vehicleType: String?
    let behavior: String?
    let ruleCount: Int?
    let updatedAt: String?
}

struct MihomoRulesResponse: Decodable, Sendable {
    let rules: [MihomoRuleEntry]?
}

struct MihomoRuleExtra: Decodable, Sendable, Equatable {
    let disabled: Bool?

    init(disabled: Bool? = nil) {
        self.disabled = disabled
    }
}

struct MihomoRuleEntry: Decodable, Sendable, Equatable {
    let index: Int?
    let type: String?
    let payload: String?
    let proxy: String?
    let extra: MihomoRuleExtra?

    init(
        index: Int? = nil,
        type: String?,
        payload: String?,
        proxy: String?,
        extra: MihomoRuleExtra? = nil
    ) {
        self.index = index
        self.type = type
        self.payload = payload
        self.proxy = proxy
        self.extra = extra
    }
}

enum MihomoClientError: Error, LocalizedError, Sendable {
    case transport(UnixSocketHTTPError)
    case httpStatus(Int, String)
    case decodeFailed

    var errorDescription: String? {
        switch self {
        case .transport(let err):
            return err.localizedDescription
        case .httpStatus(let code, let detail):
            if detail.isEmpty {
                return L10n.t("Clash core returned HTTP \(code)", "Clash 内核返回异常状态码 HTTP \(code)")
            }
            return L10n.t("Clash core HTTP \(code): \(detail)", "Clash 内核返回 HTTP \(code)：\(detail)")
        case .decodeFailed:
            return L10n.t("Failed to decode JSON from Clash core", "无法解析 Clash 内核返回的 JSON 数据")
        }
    }
}

protocol MihomoRuleAPI: Sendable {
    func fetchRuleProviders() -> Result<[String: MihomoRuleProvider], MihomoClientError>
    func reloadRuleProvider(name: String) -> Result<Void, MihomoClientError>
    func closeConnection(id: String) -> Result<Void, MihomoClientError>
    func fetchActiveConnections() -> [MihomoConnection]?
}

extension MihomoRuleAPI {
    func fetchActiveConnections() -> [MihomoConnection]? {
        nil
    }
}

protocol MihomoProxyAPI: Sendable {
    func fetchProxiesResult() -> Result<[String: MihomoProxyEntry], MihomoClientError>
    func selectProxy(group: String, nodeName: String) -> Result<Void, MihomoClientError>
    func testProxyDelay(nodeName: String, testURL: String, timeoutMs: Int) -> Result<Int, MihomoClientError>
}

// MARK: - Live Mihomo Unix Socket Client (Multi-Mode Auto-Discovery)

final class MihomoClient: MihomoRuleAPI, MihomoProxyAPI, @unchecked Sendable {
    private let lock = NSLock()
    private let fixedSocketPath: String?
    private var customSocketPathOverride: String = ""

    init(socketPath: String? = nil) {
        self.fixedSocketPath = socketPath
    }

    static func candidateSocketPaths(uid: uid_t = getuid()) -> [String] {
        [
            "/var/run/clash-verge-service/users/\(uid)/verge-mihomo.sock",
            "/tmp/verge/verge-mihomo.sock",
            "/tmp/verge-mihomo.sock"
        ]
    }

    static func defaultSocketPath(customOverride: String? = nil, uid: uid_t = getuid()) -> String {
        if let custom = customOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        let candidates = candidateSocketPaths(uid: uid)
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            return path
        }
        return candidates[0]
    }

    func setCustomSocketPath(_ raw: String) {
        lock.lock()
        customSocketPathOverride = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.unlock()
    }

    var socketPath: String {
        if let fixedSocketPath {
            return fixedSocketPath
        }
        lock.lock()
        let custom = customSocketPathOverride
        lock.unlock()
        return Self.defaultSocketPath(customOverride: custom)
    }

    func fetchConnections() -> MihomoConnectionsResponse? {
        guard let data = UnixSocketHTTP.get(socketPath: socketPath, endpoint: "/connections") else {
            return nil
        }
        return try? JSONDecoder().decode(MihomoConnectionsResponse.self, from: data)
    }

    func fetchActiveConnections() -> [MihomoConnection]? {
        fetchConnections()?.connections
    }

    func fetchProxies() -> MihomoProxiesResponse? {
        guard let data = UnixSocketHTTP.get(socketPath: socketPath, endpoint: "/proxies") else {
            return nil
        }
        return try? JSONDecoder().decode(MihomoProxiesResponse.self, from: data)
    }

    func fetchProxiesResult() -> Result<[String: MihomoProxyEntry], MihomoClientError> {
        switch UnixSocketHTTP.request(socketPath: socketPath, method: "GET", endpoint: "/proxies", timeoutSeconds: 3) {
        case .failure(let err):
            return .failure(.transport(err))
        case .success(let resp):
            guard resp.isSuccess else {
                return .failure(.httpStatus(resp.statusCode, extractErrorMessage(resp.body)))
            }
            guard let decoded = try? JSONDecoder().decode(MihomoProxiesResponse.self, from: resp.body) else {
                return .failure(.decodeFailed)
            }
            return .success(decoded.proxies ?? [:])
        }
    }

    func selectProxy(group: String, nodeName: String) -> Result<Void, MihomoClientError> {
        let encodedGroup = encodeURIComponent(group)
        guard let body = try? JSONSerialization.data(withJSONObject: ["name": nodeName]) else {
            return .failure(.decodeFailed)
        }
        switch UnixSocketHTTP.request(
            socketPath: socketPath,
            method: "PUT",
            endpoint: "/proxies/\(encodedGroup)",
            jsonBody: body,
            timeoutSeconds: 3
        ) {
        case .failure(let err):
            return .failure(.transport(err))
        case .success(let resp):
            guard resp.isSuccess else {
                return .failure(.httpStatus(resp.statusCode, extractErrorMessage(resp.body)))
            }
            return .success(())
        }
    }

    func testProxyDelay(
        nodeName: String,
        testURL: String = "https://www.gstatic.com/generate_204",
        timeoutMs: Int = 4000
    ) -> Result<Int, MihomoClientError> {
        let encodedNode = encodeURIComponent(nodeName)
        let encodedURL = encodeURIComponent(testURL)
        let clampedTimeout = max(1000, min(10_000, timeoutMs))
        let socketTimeout = max(2, (clampedTimeout / 1000) + 2)
        let endpoint = "/proxies/\(encodedNode)/delay?url=\(encodedURL)&timeout=\(clampedTimeout)"

        switch UnixSocketHTTP.request(
            socketPath: socketPath,
            method: "GET",
            endpoint: endpoint,
            timeoutSeconds: socketTimeout
        ) {
        case .failure(let err):
            return .failure(.transport(err))
        case .success(let resp):
            guard resp.isSuccess else {
                return .failure(.httpStatus(resp.statusCode, extractErrorMessage(resp.body)))
            }
            guard let decoded = try? JSONDecoder().decode(MihomoProxyDelayResponse.self, from: resp.body),
                  let delay = decoded.delay,
                  delay > 0 else {
                return .failure(.httpStatus(504, "Timeout"))
            }
            return .success(delay)
        }
    }

    func fetchRules() -> [MihomoRuleEntry]? {
        guard let data = UnixSocketHTTP.get(socketPath: socketPath, endpoint: "/rules", timeoutSeconds: 4) else {
            return nil
        }
        return (try? JSONDecoder().decode(MihomoRulesResponse.self, from: data))?.rules
    }

    func fetchRuleProviders() -> Result<[String: MihomoRuleProvider], MihomoClientError> {
        switch UnixSocketHTTP.request(socketPath: socketPath, method: "GET", endpoint: "/providers/rules", timeoutSeconds: 3) {
        case .failure(let err):
            return .failure(.transport(err))
        case .success(let resp):
            guard resp.isSuccess else {
                return .failure(.httpStatus(resp.statusCode, extractErrorMessage(resp.body)))
            }
            guard let decoded = try? JSONDecoder().decode(MihomoRuleProvidersResponse.self, from: resp.body) else {
                return .failure(.decodeFailed)
            }
            return .success(decoded.providers ?? [:])
        }
    }

    func reloadRuleProvider(name: String) -> Result<Void, MihomoClientError> {
        let encoded = encodePathComponent(name)
        switch UnixSocketHTTP.request(
            socketPath: socketPath,
            method: "PUT",
            endpoint: "/providers/rules/\(encoded)",
            timeoutSeconds: 5
        ) {
        case .failure(let err):
            return .failure(.transport(err))
        case .success(let resp):
            guard resp.isSuccess else {
                return .failure(.httpStatus(resp.statusCode, extractErrorMessage(resp.body)))
            }
            return .success(())
        }
    }

    func closeConnection(id: String) -> Result<Void, MihomoClientError> {
        let encoded = encodePathComponent(id)
        switch UnixSocketHTTP.request(
            socketPath: socketPath,
            method: "DELETE",
            endpoint: "/connections/\(encoded)",
            timeoutSeconds: 2
        ) {
        case .failure(let err):
            return .failure(.transport(err))
        case .success(let resp):
            // 404 means the connection already ended naturally — treat as idempotent success.
            if resp.isSuccess || resp.statusCode == 404 {
                return .success(())
            }
            return .failure(.httpStatus(resp.statusCode, extractErrorMessage(resp.body)))
        }
    }

    private func encodePathComponent(_ raw: String) -> String {
        encodeURIComponent(raw)
    }

    private func encodeURIComponent(_ raw: String) -> String {
        let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return raw.addingPercentEncoding(withAllowedCharacters: unreserved) ?? raw
    }

    private func extractErrorMessage(_ body: Data) -> String {
        guard !body.isEmpty else { return "" }
        if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let msg = json["message"] as? String {
            return msg
        }
        return String(data: body.prefix(160), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
