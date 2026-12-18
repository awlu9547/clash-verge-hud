import Foundation
import Network

/// Strictly local loopback (`127.0.0.1:17899`) read-only HTTP server serving Mihomo classical rule-provider YAML files.
final class LoopbackRuleServer: @unchecked Sendable {
    static let defaultPort: UInt16 = 17899

    let port: UInt16
    private let queue = DispatchQueue(label: "io.github.awlu9547.clashvergehud.loopback", qos: .utility)
    private let lock = NSLock()
    private var listener: NWListener?
    private var payloads: [RouteLane: Data] = [
        .dedicated: Data("payload: []\n".utf8),
        .direct: Data("payload: []\n".utf8),
        .proxy: Data("payload: []\n".utf8)
    ]
    private var _isListening: Bool = false
    private var _lastError: String? = nil
    private var _legacyProxyPath: String? = nil
    private var retryCount: Int = 0
    private var pendingRetryWork: DispatchWorkItem?
    private var manuallyStopped: Bool = false

    var onStateChanged: (@Sendable (Bool, String?) -> Void)?

    var isListening: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isListening
    }

    var lastError: String? {
        lock.lock()
        defer { lock.unlock() }
        return _lastError
    }

    init(port: UInt16 = LoopbackRuleServer.defaultPort) {
        self.port = port
    }

    func setLegacyProxyAliasPath(_ path: String?) {
        lock.lock()
        _legacyProxyPath = path
        lock.unlock()
    }

    func updatePayloads(_ yamlByLane: [RouteLane: String]) {
        lock.lock()
        for (lane, yaml) in yamlByLane {
            payloads[lane] = Data(yaml.utf8)
        }
        lock.unlock()
    }

    func payloadData(for lane: RouteLane) -> Data {
        lock.lock()
        defer { lock.unlock() }
        return payloads[lane] ?? Data("payload: []\n".utf8)
    }

    func ensureListening() {
        lock.lock()
        let active = _isListening
        lock.unlock()
        if !active {
            start()
        }
    }

    func start() {
        stopInternal(manual: false)
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            updateState(listening: false, error: L10n.t("Invalid loopback port \(port)", "无效监听端口 \(port)"))
            return
        }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)

        do {
            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.lock.lock()
                    self.retryCount = 0
                    self.pendingRetryWork?.cancel()
                    self.pendingRetryWork = nil
                    self.lock.unlock()
                    self.updateState(listening: true, error: nil)
                case .failed(let err):
                    self.updateState(listening: false, error: L10n.t("Loopback 127.0.0.1:\(self.port) failed: \(err.localizedDescription)", "本地规则服务 127.0.0.1:\(self.port) 启动失败：\(err.localizedDescription)"))
                    self.scheduleRetryIfNeeded()
                case .cancelled:
                    self.updateState(listening: false, error: nil)
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            lock.lock()
            self.listener = newListener
            lock.unlock()
            newListener.start(queue: queue)
        } catch {
            updateState(listening: false, error: L10n.t("Unable to bind 127.0.0.1:\(port): \(error.localizedDescription)", "无法绑定 127.0.0.1:\(port)：\(error.localizedDescription)"))
            scheduleRetryIfNeeded()
        }
    }

    func stop() {
        stopInternal(manual: true)
    }

    private func stopInternal(manual: Bool) {
        lock.lock()
        manuallyStopped = manual
        let existing = listener
        listener = nil
        _isListening = false
        pendingRetryWork?.cancel()
        pendingRetryWork = nil
        if manual {
            retryCount = 0
        }
        lock.unlock()
        existing?.cancel()
    }

    private func scheduleRetryIfNeeded() {
        let delays: [TimeInterval] = [2.0, 5.0, 15.0]
        lock.lock()
        guard !manuallyStopped, retryCount < delays.count else {
            lock.unlock()
            return
        }
        let delay = delays[retryCount]
        retryCount += 1
        pendingRetryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.start()
        }
        pendingRetryWork = work
        lock.unlock()
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func updateState(listening: Bool, error: String?) {
        lock.lock()
        _isListening = listening
        _lastError = error
        let callback = onStateChanged
        lock.unlock()
        callback?(listening, error)
    }

    private final class ConnectionCompletionFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false

        func markDone() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        let flag = ConnectionCompletionFlag()
        queue.asyncAfter(deadline: .now() + 5.0) {
            if flag.markDone() {
                connection.cancel()
            }
        }

        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, error in
            guard flag.markDone() else { return }
            guard let self, error == nil, let data, !data.isEmpty else {
                connection.cancel()
                return
            }
            let response = self.buildHTTPResponse(for: data)
            connection.send(content: response, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }

    func buildHTTPResponse(for requestData: Data) -> Data {
        guard let text = String(data: requestData, encoding: .utf8),
              let firstLine = text.components(separatedBy: "\r\n").first else {
            return makeResponse(status: "400 Bad Request", contentType: "text/plain; charset=utf-8", body: Data("Bad Request\n".utf8), headOnly: false)
        }

        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else {
            return makeResponse(status: "400 Bad Request", contentType: "text/plain; charset=utf-8", body: Data("Bad Request\n".utf8), headOnly: false)
        }

        let method = parts[0].uppercased()
        let rawPath = String(parts[1])
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath

        guard method == "GET" || method == "HEAD" else {
            return makeResponse(status: "405 Method Not Allowed", contentType: "text/plain; charset=utf-8", body: Data("Method Not Allowed\n".utf8), headOnly: false)
        }

        let headOnly = (method == "HEAD")
        lock.lock()
        let legacyProxyPath = _legacyProxyPath
        lock.unlock()
        switch path {
        case "/rules/dedicated.yaml", "/rules/static.yaml":
            return makeResponse(status: "200 OK", contentType: "text/yaml; charset=utf-8", body: payloadData(for: .dedicated), headOnly: headOnly)
        case "/rules/direct.yaml":
            return makeResponse(status: "200 OK", contentType: "text/yaml; charset=utf-8", body: payloadData(for: .direct), headOnly: headOnly)
        case "/rules/proxy.yaml":
            return makeResponse(status: "200 OK", contentType: "text/yaml; charset=utf-8", body: payloadData(for: .proxy), headOnly: headOnly)
        case let p where legacyProxyPath != nil && p == legacyProxyPath:
            return makeResponse(status: "200 OK", contentType: "text/yaml; charset=utf-8", body: payloadData(for: .proxy), headOnly: headOnly)
        case "/health":
            return makeResponse(status: "200 OK", contentType: "text/plain; charset=utf-8", body: Data("ok\n".utf8), headOnly: headOnly)
        default:
            return makeResponse(status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Not Found\n".utf8), headOnly: headOnly)
        }
    }

    private func makeResponse(status: String, contentType: String, body: Data, headOnly: Bool) -> Data {
        let header = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        var out = Data(header.utf8)
        if !headOnly {
            out.append(body)
        }
        return out
    }
}
