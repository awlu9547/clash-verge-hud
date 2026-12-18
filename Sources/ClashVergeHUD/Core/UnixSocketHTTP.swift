import Foundation
import Darwin

struct UnixHTTPResponse: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data

    var isSuccess: Bool {
        (200..<300).contains(statusCode)
    }
}

enum UnixSocketHTTPError: Error, LocalizedError, Sendable {
    case socketCreateFailed
    case socketPathTooLong
    case connectFailed(Int32)
    case sendFailed
    case malformedResponse

    var errorDescription: String? {
        switch self {
        case .socketCreateFailed:
            return L10n.t("Failed to create local Unix socket", "无法创建本地通信套接字")
        case .socketPathTooLong:
            return L10n.t("Clash socket path is too long", "Clash 内核套接字路径过长")
        case .connectFailed(let code):
            return L10n.t("Cannot connect to Clash Verge core (errno=\(code))", "无法连接 Clash Verge 内核（errno=\(code)）")
        case .sendFailed:
            return L10n.t("Failed sending request to Clash core", "向 Clash 内核发送请求失败")
        case .malformedResponse:
            return L10n.t("Malformed response from Clash core", "Clash 内核返回了无法解析的响应")
        }
    }
}

enum UnixSocketHTTP {
    static func request(
        socketPath: String,
        method: String,
        endpoint: String,
        jsonBody: Data? = nil,
        timeoutSeconds: Int = 2
    ) -> Result<UnixHTTPResponse, UnixSocketHTTPError> {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure(.socketCreateFailed) }
        defer { Darwin.close(fd) }

        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else { return .failure(.socketPathTooLong) }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for i in 0..<pathBytes.count {
                buf[i] = UInt8(bitPattern: pathBytes[i])
            }
        }

        let addrLen = socklen_t(MemoryLayout<sa_family_t>.size + pathBytes.count + 1)
        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, addrLen)
            }
        }
        guard connected == 0 else { return .failure(.connectFailed(errno)) }

        var headerLines = [
            "\(method) \(endpoint) HTTP/1.1",
            "Host: localhost",
            "Connection: close"
        ]
        if let jsonBody {
            headerLines.append("Content-Type: application/json")
            headerLines.append("Content-Length: \(jsonBody.count)")
        } else if method == "PUT" || method == "POST" {
            headerLines.append("Content-Length: 0")
        }
        let headerString = headerLines.joined(separator: "\r\n") + "\r\n\r\n"

        var payload = Data(headerString.utf8)
        if let jsonBody {
            payload.append(jsonBody)
        }

        let sentOK = payload.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var sentTotal = 0
            while sentTotal < payload.count {
                let n = Darwin.send(fd, base.advanced(by: sentTotal), payload.count - sentTotal, 0)
                if n <= 0 { return false }
                sentTotal += n
            }
            return true
        }
        guard sentOK else { return .failure(.sendFailed) }

        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = Darwin.recv(fd, &buffer, buffer.count, 0)
            if n > 0 {
                response.append(buffer, count: n)
            } else {
                break
            }
        }

        return parseHTTPResponse(response)
    }

    static func get(socketPath: String, endpoint: String, timeoutSeconds: Int = 2) -> Data? {
        switch request(socketPath: socketPath, method: "GET", endpoint: endpoint, timeoutSeconds: timeoutSeconds) {
        case .success(let resp) where resp.isSuccess:
            return resp.body
        default:
            return nil
        }
    }

    static func parseHTTPResponse(_ raw: Data) -> Result<UnixHTTPResponse, UnixSocketHTTPError> {
        let sep = Data("\r\n\r\n".utf8)
        guard let range = raw.range(of: sep) else {
            return .failure(.malformedResponse)
        }

        let headerData = raw[..<range.lowerBound]
        let rawBody = Data(raw[range.upperBound...])
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            return .failure(.malformedResponse)
        }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else {
            return .failure(.malformedResponse)
        }
        let statusParts = statusLine.split(separator: " ", maxSplits: 2)
        guard statusParts.count >= 2, let statusCode = Int(statusParts[1]) else {
            return .failure(.malformedResponse)
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
        }

        let body: Data
        if (headers["transfer-encoding"] ?? "").lowercased().contains("chunked") {
            body = decodeChunked(rawBody)
        } else {
            body = rawBody
        }

        return .success(UnixHTTPResponse(statusCode: statusCode, headers: headers, body: body))
    }

    static func decodeChunked(_ data: Data) -> Data {
        var out = Data()
        let crlf = Data("\r\n".utf8)
        var cursor = data.startIndex
        while cursor < data.endIndex {
            guard let lineEnd = data.range(of: crlf, in: cursor..<data.endIndex) else { break }
            let sizeStr = String(data: data[cursor..<lineEnd.lowerBound], encoding: .ascii)?
                .split(separator: ";").first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let chunkSize = Int(sizeStr, radix: 16), chunkSize > 0 else { break }
            let chunkStart = lineEnd.upperBound
            let chunkEnd = data.index(chunkStart, offsetBy: chunkSize, limitedBy: data.endIndex) ?? data.endIndex
            out.append(data[chunkStart..<chunkEnd])
            cursor = data.index(chunkEnd, offsetBy: 2, limitedBy: data.endIndex) ?? data.endIndex
        }
        return out
    }
}
