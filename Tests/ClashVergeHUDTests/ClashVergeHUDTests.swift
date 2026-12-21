import XCTest
@testable import ClashVergeHUD

// MARK: - Mock Mihomo API for Deterministic Rule Override Tests

final class MockMihomoRuleAPI: MihomoRuleAPI, @unchecked Sendable {
    private let lock = NSLock()
    var reloadResultByProvider: [String: Result<Void, MihomoClientError>] = [:]
    var fetchProvidersOverride: Result<[String: MihomoRuleProvider], MihomoClientError>? = nil
    var reloadedProviders: [String] = []
    var closedConnectionIDs: [String] = []
    var liveConnectionsAfterReload: [MihomoConnection]? = nil
    var loopbackServer: LoopbackRuleServer?

    func reloadRuleProvider(name: String) -> Result<Void, MihomoClientError> {
        lock.lock()
        reloadedProviders.append(name)
        let configured = reloadResultByProvider[name]
        lock.unlock()
        return configured ?? .success(())
    }

    func fetchRuleProviders() -> Result<[String: MihomoRuleProvider], MihomoClientError> {
        lock.lock()
        if let override = fetchProvidersOverride {
            lock.unlock()
            return override
        }
        let server = loopbackServer
        lock.unlock()

        var providers: [String: MihomoRuleProvider] = [:]
        for lane in RouteLane.allCases {
            let count: Int
            if let server, let text = String(data: server.payloadData(for: lane), encoding: .utf8) {
                count = text.components(separatedBy: .newlines).filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("- ") }.count
            } else {
                count = 0
            }
            providers[lane.providerName] = MihomoRuleProvider(
                name: lane.providerName,
                type: "Rule",
                vehicleType: "HTTP",
                behavior: "classical",
                ruleCount: count,
                updatedAt: nil
            )
        }
        return .success(providers)
    }

    func closeConnection(id: String) -> Result<Void, MihomoClientError> {
        lock.lock()
        closedConnectionIDs.append(id)
        lock.unlock()
        return .success(())
    }

    func fetchActiveConnections() -> [MihomoConnection]? {
        lock.lock()
        defer { lock.unlock() }
        return liveConnectionsAfterReload
    }
}

final class ClashVergeHUDTests: XCTestCase {

    // MARK: - 1. HTTP Chunked Decoding & Parsing

    func testChunkedDecodingMultiChunkAndExtensions() {
        let rawChunked = Data("5;ext=1\r\nHello\r\n7\r\n, World\r\n0\r\n\r\n".utf8)
        let decoded = UnixSocketHTTP.decodeChunked(rawChunked)
        XCTAssertEqual(String(data: decoded, encoding: .utf8), "Hello, World")
    }

    func testParseHTTPResponseChunkedAndNoContent() throws {
        let validChunked = Data(
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Type: application/json\r\n\r\nb\r\n{\"ok\":true}\r\n0\r\n\r\n".utf8
        )
        let resp = try UnixSocketHTTP.parseHTTPResponse(validChunked).get()
        XCTAssertEqual(resp.statusCode, 200)
        XCTAssertTrue(resp.isSuccess)
        XCTAssertEqual(String(data: resp.body, encoding: .utf8), "{\"ok\":true}")

        let noContent = Data("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n".utf8)
        let resp204 = try UnixSocketHTTP.parseHTTPResponse(noContent).get()
        XCTAssertEqual(resp204.statusCode, 204)
        XCTAssertTrue(resp204.isSuccess)
        XCTAssertTrue(resp204.body.isEmpty)
    }

    // MARK: - 2. Inner Deduplication & 2-Lane / 3-Lane Classification

    func testInnerRelayFilterAndLaneClassification() {
        let innerConn = MihomoConnection(
            id: "inner-1",
            metadata: MihomoMetadata(
                network: "tcp",
                type: "Inner",
                destinationIP: "203.0.113.10",
                destinationPort: "443",
                inboundPort: nil,
                inboundName: nil,
                host: nil,
                process: nil,
                processPath: nil,
                sniffHost: nil
            ),
            upload: 100,
            download: 200,
            chains: ["🇯🇵 Tokyo-01", "Proxy"],
            rule: "Match",
            rulePayload: ""
        )
        XCTAssertTrue(ConnectionClassifier.isInnerRelay(innerConn))

        let dedicatedProxies: Set<String> = ["Residential-JP", "Static-US"]
        let dedicatedListeners: Set<String> = ["local-static-listener"]

        XCTAssertEqual(
            ConnectionClassifier.classifyLane(chains: ["Residential-JP"], inboundName: "", dedicatedProxyNames: dedicatedProxies, dedicatedListenerNames: dedicatedListeners, dedicatedEnabled: true),
            .dedicated
        )
        XCTAssertEqual(
            ConnectionClassifier.classifyLane(chains: ["Proxy"], inboundName: "local-static-listener", dedicatedProxyNames: dedicatedProxies, dedicatedListenerNames: dedicatedListeners, dedicatedEnabled: true),
            .dedicated
        )
        // When dedicated lane is disabled, traffic classifies cleanly into 2 lanes (Proxy / Direct)
        XCTAssertEqual(
            ConnectionClassifier.classifyLane(chains: ["Residential-JP"], inboundName: "", dedicatedProxyNames: dedicatedProxies, dedicatedListenerNames: dedicatedListeners, dedicatedEnabled: false),
            .proxy
        )
        XCTAssertEqual(
            ConnectionClassifier.classifyLane(chains: ["DIRECT"], inboundName: "mixed-in", dedicatedProxyNames: dedicatedProxies, dedicatedListenerNames: dedicatedListeners, dedicatedEnabled: true),
            .direct
        )
        XCTAssertEqual(
            ConnectionClassifier.classifyLane(chains: ["🇯🇵 Tokyo-01", "Proxy"], inboundName: "mixed-in", dedicatedProxyNames: dedicatedProxies, dedicatedListenerNames: dedicatedListeners, dedicatedEnabled: true),
            .proxy
        )

        XCTAssertTrue(ConnectionClassifier.isHighRiskTarget(host: "api.openai.com", processPath: "", rawProcess: "curl"))
        XCTAssertFalse(ConnectionClassifier.isHighRiskTarget(host: "example.com", processPath: "/Applications/Safari.app/Contents/MacOS/Safari", rawProcess: "Safari"))
    }

    // MARK: - 3. Frozen Row Order Anti-Jump Sorting

    func testLaneOrderStabilizerLocksRowsAndSurfacesLeaks() {
        var stabilizer = LaneOrderStabilizer()
        let now = Date()

        func makeItem(id: String, name: String, active: Int, bytes: Int64, leak: Bool = false) -> LaneGroupItem {
            LaneGroupItem(
                id: id,
                lane: .proxy,
                appName: name,
                rawProcess: name,
                sampleProcessPath: "",
                inboundName: "",
                primaryDomain: "\(name).example.com",
                domains: [],
                activeCount: active,
                recentCount: 0,
                totalBytes: bytes,
                lastSeen: now,
                tag: "Proxy",
                isShortLivedOnly: active == 0,
                isLeak: leak,
                isFallback: false,
                isCurrentApp: false,
                isDedicatedListener: false,
                isTunBypassed: false,
                matchedRuleHint: "",
                exitNode: "JP-01"
            )
        }

        let first = stabilizer.sortItems([
            makeItem(id: "B", name: "Beta", active: 1, bytes: 100),
            makeItem(id: "A", name: "Alpha", active: 5, bytes: 500)
        ], freezeOrder: true)
        XCTAssertEqual(first.map(\.id), ["A", "B"])

        let second = stabilizer.sortItems([
            makeItem(id: "B", name: "Beta", active: 99, bytes: 999_999),
            makeItem(id: "A", name: "Alpha", active: 1, bytes: 10),
            makeItem(id: "C", name: "Gamma", active: 50, bytes: 50_000)
        ], freezeOrder: true)
        XCTAssertEqual(second.map(\.id), ["A", "B", "C"])

        let third = stabilizer.sortItems([
            makeItem(id: "A", name: "Alpha", active: 1, bytes: 10),
            makeItem(id: "B", name: "Beta", active: 1, bytes: 10),
            makeItem(id: "C", name: "Gamma", active: 1, bytes: 10, leak: true)
        ], freezeOrder: true)
        XCTAssertEqual(third.map(\.id), ["C", "A", "B"])
    }

    // MARK: - 4. Rule Mutual Exclusion, Verification, Rollback & Multi-Step Undo

    func testRuleOverrideMutualExclusionUndoAndRollback() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("cvh-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let server = LoopbackRuleServer(port: 0)
        let mockAPI = MockMihomoRuleAPI()
        mockAPI.loopbackServer = server
        let manager = RuleOverrideManager(appSupportDir: tempDir, loopbackServer: server, mihomoAPI: mockAPI)

        // 1) Add example.com -> direct
        let r1 = try RuleOverrideManager.buildRuleOverride(
            scope: .domain,
            host: "Example.COM",
            rawProcess: "curl",
            processPath: "",
            appDisplayName: "curl",
            targetLane: .direct
        ).get()
        let summary1 = try manager.applyReroute(override: r1, matchingConnectionIDs: ["conn-1"]).get()
        XCTAssertEqual(summary1.closedConnections, 1)
        XCTAssertEqual(mockAPI.closedConnectionIDs, ["conn-1"])
        XCTAssertEqual(manager.overrides.count, 1)
        XCTAssertEqual(manager.overrides.first?.lane, .direct)
        XCTAssertTrue(String(data: server.payloadData(for: .direct), encoding: .utf8)!.contains("DOMAIN,example.com"))

        // 2) Move same example.com -> dedicated: must deduplicate & reload BOTH direct and dedicated
        mockAPI.reloadedProviders.removeAll()
        let r2 = try RuleOverrideManager.buildRuleOverride(
            scope: .domain,
            host: "example.com",
            rawProcess: "curl",
            processPath: "",
            appDisplayName: "curl",
            targetLane: .dedicated
        ).get()
        _ = try manager.applyReroute(override: r2, matchingConnectionIDs: ["conn-2"]).get()
        XCTAssertEqual(manager.overrides.count, 1)
        XCTAssertEqual(manager.overrides.first?.lane, .dedicated)
        XCTAssertEqual(Set(mockAPI.reloadedProviders), Set(["cvh-direct", "cvh-dedicated"]))
        XCTAssertEqual(String(data: server.payloadData(for: .direct), encoding: .utf8), "payload: []\n")
        XCTAssertTrue(String(data: server.payloadData(for: .dedicated), encoding: .utf8)!.contains("DOMAIN,example.com"))

        // 3) Undo step 2 -> returns example.com to direct
        _ = try manager.undoLastAction { _ in ["conn-3"] }.get()
        XCTAssertEqual(manager.overrides.count, 1)
        XCTAssertEqual(manager.overrides.first?.lane, .direct)
        XCTAssertTrue(mockAPI.closedConnectionIDs.contains("conn-3"))

        // 4) Simulate verification mismatch on next mutation -> must rollback cleanly
        mockAPI.fetchProvidersOverride = .success([
            "cvh-proxy": MihomoRuleProvider(name: "cvh-proxy", type: "Rule", vehicleType: "HTTP", behavior: "classical", ruleCount: 99, updatedAt: nil)
        ])
        let r3 = try RuleOverrideManager.buildRuleOverride(
            scope: .domain,
            host: "other.dev",
            rawProcess: "curl",
            processPath: "",
            appDisplayName: "curl",
            targetLane: .proxy
        ).get()
        let failed = manager.applyReroute(override: r3, matchingConnectionIDs: ["conn-4"])
        if case .success = failed {
            XCTFail("Expected verification mismatch error")
        }
        XCTAssertEqual(manager.overrides.count, 1)
        XCTAssertEqual(manager.overrides.first?.value, "example.com")
        XCTAssertEqual(String(data: server.payloadData(for: .proxy), encoding: .utf8), "payload: []\n")

        // 5) Undo step 1 -> empty rules again
        mockAPI.fetchProvidersOverride = nil
        _ = try manager.undoLastAction { _ in [] }.get()
        XCTAssertTrue(manager.overrides.isEmpty)
        XCTAssertFalse(manager.canUndo)
    }

    // MARK: - 5. Script Fence Injection, Global Script Fallback, Idempotency & Backup/Restore

    func testEnhanceScriptMountIdempotencyAndRestore() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("cvh-script-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let sampleScript = """
        function main(config, profileName) {
          return config;
        }
        """

        let scriptURL = tempDir.appendingPathComponent("Script.js")
        try sampleScript.write(to: scriptURL, atomically: true, encoding: .utf8)

        let server = LoopbackRuleServer(port: 17899)
        let manager = RuleOverrideManager(appSupportDir: tempDir.appendingPathComponent("support"), loopbackServer: server, mihomoAPI: MockMihomoRuleAPI())

        // Mount once
        let backup1 = try manager.mountEnhanceScript(
            scriptPath: scriptURL.path,
            mainGroupHint: "Proxy",
            dedicatedProxyName: "Dedicated-Exit",
            blockDedicatedUDP: true
        ).get()
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup1.path))
        let mountedOnce = try String(contentsOf: scriptURL, encoding: .utf8)
        XCTAssertTrue(RuleOverrideManager.containsFencedBlock(mountedOnce))
        XCTAssertTrue(mountedOnce.contains("http://127.0.0.1:17899/rules/dedicated.yaml"))
        XCTAssertTrue(mountedOnce.contains("http://127.0.0.1:17899/rules/proxy.yaml"))
        XCTAssertTrue(mountedOnce.contains("AND,((RULE-SET,cvh-dedicated),(NETWORK,UDP)),REJECT"))

        // Mount twice -> strictly idempotent
        _ = try manager.mountEnhanceScript(
            scriptPath: scriptURL.path,
            mainGroupHint: "Proxy",
            dedicatedProxyName: "Dedicated-Exit",
            blockDedicatedUDP: true
        ).get()
        let mountedTwice = try String(contentsOf: scriptURL, encoding: .utf8)
        XCTAssertEqual(mountedOnce, mountedTwice)
        XCTAssertEqual(mountedTwice.components(separatedBy: RuleOverrideManager.beginMarker).count - 1, 1)

        // Pure removal recovers exact original content
        let stripped = RuleOverrideManager.removeFencedBlock(from: mountedTwice)
        XCTAssertEqual(stripped, sampleScript)

        // Restore via manager recovers exact original file from .original backup
        _ = try manager.restoreOriginalScript(scriptPath: scriptURL.path).get()
        let restored = try String(contentsOf: scriptURL, encoding: .utf8)
        XCTAssertEqual(restored, sampleScript)
        XCTAssertFalse(RuleOverrideManager.containsFencedBlock(restored))
    }

    func testConfigReaderFallsBackToGlobalScriptJS() throws {
        let baseDir = FileManager.default.temporaryDirectory.appendingPathComponent("cvh-base-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }
        let profilesDir = baseDir.appendingPathComponent("profiles", isDirectory: true)
        try FileManager.default.createDirectory(at: profilesDir, withIntermediateDirectories: true)

        let profilesYAML = """
        current: demo-profile
        items:
        - uid: Script
          type: script
          file: Script.js
        - uid: demo-profile
          type: remote
          name: DemoSub
          selected:
            - name: Proxy
              now: Tokyo-01
        """
        try profilesYAML.write(to: baseDir.appendingPathComponent("profiles.yaml"), atomically: true, encoding: .utf8)
        try "function main(config) { return config; }\n".write(
            to: profilesDir.appendingPathComponent("Script.js"),
            atomically: true,
            encoding: .utf8
        )

        let reader = ClashConfigReader(clashBaseDir: baseDir.path)
        let snapshot = reader.loadSnapshot()
        XCTAssertEqual(snapshot.quota.profileName, "DemoSub")
        XCTAssertEqual(snapshot.mainSelectorGroupName, "Proxy")
        XCTAssertEqual(snapshot.activeScriptIsGlobalFallback, true)
        XCTAssertTrue(snapshot.activeScriptPath?.hasSuffix("/profiles/Script.js") == true)
    }

    // MARK: - 6. Loopback HTTP Routing & TUN CIDR Check

    func testLoopbackServerHTTPRoutingAndCIDRCheck() {
        let server = LoopbackRuleServer(port: 17899)
        server.updatePayloads([
            .direct: "payload:\n  - 'DOMAIN,example.com'\n",
            .dedicated: "payload:\n  - 'DOMAIN,api.openai.com'\n",
            .proxy: "payload: []\n"
        ])

        let getDirect = server.buildHTTPResponse(for: Data("GET /rules/direct.yaml HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8))
        let directStr = String(data: getDirect, encoding: .utf8)!
        XCTAssertTrue(directStr.hasPrefix("HTTP/1.1 200 OK"))
        XCTAssertTrue(directStr.contains("DOMAIN,example.com"))

        // Legacy /rules/static.yaml alias resolves to dedicated payload
        let getStaticAlias = server.buildHTTPResponse(for: Data("GET /rules/static.yaml HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8))
        XCTAssertTrue(String(data: getStaticAlias, encoding: .utf8)!.contains("DOMAIN,api.openai.com"))

        let getProxy = server.buildHTTPResponse(for: Data("GET /rules/proxy.yaml HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8))
        XCTAssertTrue(String(data: getProxy, encoding: .utf8)!.hasPrefix("HTTP/1.1 200 OK"))

        let postDenied = server.buildHTTPResponse(for: Data("POST /rules/direct.yaml HTTP/1.1\r\n\r\n".utf8))
        XCTAssertTrue(String(data: postDenied, encoding: .utf8)!.hasPrefix("HTTP/1.1 405 Method Not Allowed"))

        let notFound = server.buildHTTPResponse(for: Data("GET /secret HTTP/1.1\r\n\r\n".utf8))
        XCTAssertTrue(String(data: notFound, encoding: .utf8)!.hasPrefix("HTTP/1.1 404 Not Found"))

        XCTAssertTrue(ClashConfigReader.isIPv4("192.168.1.50", containedInAnyCIDR: ["192.168.0.0/16", "203.0.113.10/32"]))
        XCTAssertTrue(ClashConfigReader.isIPv4("203.0.113.10", containedInAnyCIDR: ["203.0.113.10/32"]))
        XCTAssertFalse(ClashConfigReader.isIPv4("8.8.8.8", containedInAnyCIDR: ["192.168.0.0/16", "203.0.113.10/32"]))
    }

    // MARK: - 7. App Bundle Regex, CLI ProcessName & IPv4 Rule Builders + Legacy JSON Migration

    func testRuleBuildersAndLegacyLaneSettingsMigration() throws {
        let appRule = try RuleOverrideManager.buildRuleOverride(
            scope: .app,
            host: "update.code.visualstudio.com",
            rawProcess: "Code Helper",
            processPath: "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper.app/Contents/MacOS/Code Helper",
            appDisplayName: "VS Code",
            targetLane: .direct
        ).get()
        XCTAssertEqual(appRule.matchType, .processPathRegex)
        XCTAssertEqual(appRule.mihomoRuleLine, "PROCESS-PATH-REGEX,^/Applications/Visual Studio Code\\.app/")

        let cliRule = try RuleOverrideManager.buildRuleOverride(
            scope: .app,
            host: "api.github.com",
            rawProcess: "gh",
            processPath: "/Users/alice/.local/bin/gh",
            appDisplayName: "gh",
            targetLane: .direct
        ).get()
        XCTAssertEqual(cliRule.matchType, .processName)
        XCTAssertEqual(cliRule.mihomoRuleLine, "PROCESS-NAME,gh")

        let ipv4Rule = try RuleOverrideManager.buildRuleOverride(
            scope: .domain,
            host: "1.1.1.1",
            rawProcess: "",
            processPath: "",
            appDisplayName: "curl",
            targetLane: .proxy
        ).get()
        XCTAssertEqual(ipv4Rule.matchType, .ipCIDR)
        XCTAssertEqual(ipv4Rule.mihomoRuleLine, "IP-CIDR,1.1.1.1/32,no-resolve")

        // Backward-compatible RouteLane decoding for legacy saved rules.json
        let legacyLanesJSON = Data(#"["static", "legacy_provider", "direct"]"#.utf8)
        let decodedLanes = try JSONDecoder().decode([RouteLane].self, from: legacyLanesJSON)
        XCTAssertEqual(decodedLanes, [.dedicated, .proxy, .direct])

        // Backward-compatible HUDSettings v1 -> v2 auto-migration
        let legacySettingsJSON = Data(#"{"enableHighRiskGuard":true,"staticIPCycleStartISO":"2026-01-15","lowQuotaPercentThreshold":20}"#.utf8)
        let migrated = try JSONDecoder().decode(HUDSettings.self, from: legacySettingsJSON)
        XCTAssertEqual(migrated.settingsSchemaVersion, HUDSettings.currentSchemaVersion)
        XCTAssertTrue(migrated.enableDedicatedLane)
        XCTAssertTrue(migrated.enableHighRiskGuard)
        XCTAssertEqual(migrated.staticIPCycleStartISO, "2026-01-15")
        XCTAssertEqual(migrated.lowQuotaPercentThreshold, 20)

        // Fresh default settings start clean in 2-lane mode
        let fresh = HUDSettings()
        XCTAssertFalse(fresh.enableDedicatedLane)
        XCTAssertFalse(fresh.enableHighRiskGuard)
        XCTAssertFalse(fresh.enableStaticIPHealthCheck)
        XCTAssertEqual(fresh.staticIPCycleStartISO, "")
    }

    // MARK: - 8. RouteSimulator (Bypass + HUD Top Rules + Mihomo /rules + Proxy Chain)

    func testRouteSimulatorHostExtractionAndPrecedence() throws {
        XCTAssertNil(RouteSimulator.extractQueryableHost(from: "Chrome"))
        XCTAssertNil(RouteSimulator.extractQueryableHost(from: "Safari"))
        XCTAssertNil(RouteSimulator.extractQueryableHost(from: "api."))
        XCTAssertNil(RouteSimulator.extractQueryableHost(from: "api.a"))
        XCTAssertEqual(RouteSimulator.extractQueryableHost(from: "https://API.Anthropic.com:443/v1/messages?x=1"), "api.anthropic.com")
        XCTAssertEqual(RouteSimulator.extractQueryableHost(from: "203.0.113.10"), "203.0.113.10")

        let proxies: [String: MihomoProxyEntry] = [
            "Proxy": MihomoProxyEntry(name: "Proxy", type: "Selector", now: "🇯🇵 Tokyo-04", all: ["🇯🇵 Tokyo-01", "🇯🇵 Tokyo-04"]),
            "Fallback": MihomoProxyEntry(name: "Fallback", type: "Selector", now: "Proxy", all: ["Proxy", "DIRECT"]),
            "Domestic": MihomoProxyEntry(name: "Domestic", type: "Selector", now: "DIRECT", all: ["DIRECT"]),
            "Streaming": MihomoProxyEntry(name: "Streaming", type: "Selector", now: "DIRECT", all: ["DIRECT"]),
            "AdBlock": MihomoProxyEntry(name: "AdBlock", type: "Selector", now: "REJECT", all: ["REJECT"])
        ]

        let rules: [MihomoRuleEntry] = [
            MihomoRuleEntry(index: 0, type: "DomainSuffix", payload: "corp.example.com", proxy: "DIRECT"),
            MihomoRuleEntry(index: 1, type: "AND", payload: "((DomainSuffix,openai.com) && (Network,udp))", proxy: "REJECT"),
            MihomoRuleEntry(index: 2, type: "DomainSuffix", payload: "openai.com", proxy: "Residential-JP"),
            MihomoRuleEntry(index: 3, type: "DomainSuffix", payload: "anthropic.com", proxy: "Proxy"),
            MihomoRuleEntry(index: 4, type: "DomainSuffix", payload: "media.example.org", proxy: "Streaming"),
            MihomoRuleEntry(index: 5, type: "DomainSuffix", payload: "ads-track.example", proxy: "AdBlock"),
            MihomoRuleEntry(index: 6, type: "GeoIP", payload: "cn", proxy: "Domestic"),
            MihomoRuleEntry(index: 7, type: "DomainKeyword", payload: ".", proxy: "Fallback"),
            MihomoRuleEntry(index: 8, type: "Match", payload: "", proxy: "Fallback")
        ]

        var bypass = BypassSummary()
        bypass.tunExcludedRawCIDRs = ["192.168.0.0/16", "203.0.113.10/32"]
        bypass.systemBypassDomains = ["*.corp.example.com", "*.local"]

        let dedicatedSet: Set<String> = ["Residential-JP"]

        // 1) TUN route-exclude IP bypasses Clash completely
        let tunSim = RouteSimulator.simulate(
            rawQuery: "203.0.113.10",
            managedOverrides: [],
            mountStatus: .ready,
            mihomoRules: rules,
            proxies: proxies,
            dedicatedProxyNames: dedicatedSet,
            primaryDedicatedProxy: "Residential-JP",
            bypassSummary: bypass,
            activeNode: "🇯🇵 Tokyo-04",
            mainSelectorGroupName: "Proxy"
        )
        XCTAssertEqual(tunSim?.predictedLane, .direct)
        XCTAssertTrue(tunSim?.matchedRuleText.contains("203.0.113.10/32") == true)
        XCTAssertEqual(tunSim?.canPresetRule, false)

        // 2) AND UDP-only block must not mark openai.com as rejected; TCP resolves to Residential-JP
        let oaiSim = RouteSimulator.simulate(
            rawQuery: "api.openai.com",
            managedOverrides: [],
            mountStatus: .ready,
            mihomoRules: rules,
            proxies: proxies,
            dedicatedProxyNames: dedicatedSet,
            primaryDedicatedProxy: "Residential-JP",
            bypassSummary: bypass,
            activeNode: "🇯🇵 Tokyo-04",
            mainSelectorGroupName: "Proxy"
        )
        XCTAssertEqual(oaiSim?.predictedLane, .dedicated)
        XCTAssertEqual(oaiSim?.isRejected, false)
        XCTAssertEqual(oaiSim?.exitDisplay, "Residential-JP")
        XCTAssertTrue(oaiSim?.notes.contains(where: { $0.contains("UDP") }) == true)

        // 3) Selector group chaining: anthropic.com -> Proxy -> 🇯🇵 Tokyo-04
        let claudeSim = RouteSimulator.simulate(
            rawQuery: "https://api.anthropic.com/v1/messages",
            managedOverrides: [],
            mountStatus: .ready,
            mihomoRules: rules,
            proxies: proxies,
            dedicatedProxyNames: dedicatedSet,
            primaryDedicatedProxy: "Residential-JP",
            bypassSummary: bypass,
            activeNode: "🇯🇵 Tokyo-04",
            mainSelectorGroupName: "Proxy"
        )
        XCTAssertEqual(claudeSim?.predictedLane, .proxy)
        XCTAssertEqual(claudeSim?.proxyChain, ["Proxy", "🇯🇵 Tokyo-04"])

        // 4) Multi-hop domestic selector group: media.example.org -> Streaming -> DIRECT
        let directSim = RouteSimulator.simulate(
            rawQuery: "www.media.example.org",
            managedOverrides: [],
            mountStatus: .ready,
            mihomoRules: rules,
            proxies: proxies,
            dedicatedProxyNames: dedicatedSet,
            bypassSummary: bypass,
            mainSelectorGroupName: "Proxy"
        )
        XCTAssertEqual(directSim?.predictedLane, .direct)
        XCTAssertEqual(directSim?.exitDisplay, "DIRECT")

        // 5) HUD top rule overrides Mihomo base rule
        let preset = try RuleOverrideManager.buildRuleOverride(
            scope: .domain,
            host: "api.anthropic.com",
            rawProcess: "",
            processPath: "",
            appDisplayName: "api.anthropic.com",
            targetLane: .dedicated
        ).get()
        let overriddenSim = RouteSimulator.simulate(
            rawQuery: "api.anthropic.com",
            managedOverrides: [preset],
            mountStatus: .ready,
            mihomoRules: rules,
            proxies: proxies,
            dedicatedProxyNames: dedicatedSet,
            primaryDedicatedProxy: "Residential-JP",
            bypassSummary: bypass,
            mainSelectorGroupName: "Proxy"
        )
        XCTAssertEqual(overriddenSim?.predictedLane, .dedicated)
        XCTAssertTrue(overriddenSim?.ruleSourceLabel.contains("cvh-dedicated") == true)

        // 6) Ad-block REJECT group resolves as rejected
        let adSim = RouteSimulator.simulate(
            rawQuery: "pixel.ads-track.example",
            managedOverrides: [],
            mountStatus: .ready,
            mihomoRules: rules,
            proxies: proxies,
            bypassSummary: bypass,
            mainSelectorGroupName: "Proxy"
        )
        XCTAssertEqual(adSim?.isRejected, true)
        XCTAssertNil(adSim?.predictedLane)

        // 7) Loopback marks canPresetRule == false
        let localSim = RouteSimulator.simulate(
            rawQuery: "localhost",
            managedOverrides: [],
            mountStatus: .ready,
            mihomoRules: rules,
            proxies: proxies,
            mainSelectorGroupName: "Proxy"
        )
        XCTAssertEqual(localSim?.canPresetRule, false)
        XCTAssertTrue(LaunchAtLoginStatus.requiresApproval.isRegistered)
        XCTAssertFalse(LaunchAtLoginStatus.disabled.isRegistered)
    }

    // MARK: - 9. AlertGuardEngine (Optional Dedicated Guard, Quota, 5-Min Traffic Spike & Cooldown)

    func testAlertGuardEngineLeakCustomListQuotaAndTrafficSpikeCooldown() throws {
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        var settings = HUDSettings()
        settings.enableDedicatedLane = true
        settings.enableHighRiskGuard = true
        settings.highRiskKeywords.append("perplexity.ai")
        var engine = AlertGuardEngine(settings: settings)

        var normalQuota = QuotaInfo(
            profileName: "CloudSub",
            activeNode: "🇯🇵 Tokyo-04",
            uploadBytes: 10 * 1_073_741_824,
            downloadBytes: 90 * 1_073_741_824,
            totalBytes: 500 * 1_073_741_824,
            expireDate: t0.addingTimeInterval(30 * 86_400)
        )

        let poll0 = engine.evaluate(
            connections: [
                ProxyConnectionSample(
                    id: "old-chrome",
                    baseAppName: "Chrome",
                    host: "cdn.video.example",
                    processPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
                    rawProcess: "Google Chrome",
                    lane: .proxy,
                    isRejected: false,
                    exitNode: "🇯🇵 Tokyo-04",
                    totalBytes: 900 * 1_048_576
                ),
                ProxyConnectionSample(
                    id: "leak-ai",
                    baseAppName: "Cursor",
                    host: "perplexity.ai",
                    processPath: "/Applications/Cursor.app/Contents/MacOS/Cursor",
                    rawProcess: "Cursor",
                    lane: .proxy,
                    isRejected: false,
                    exitNode: "🇯🇵 Tokyo-04",
                    totalBytes: 1024
                )
            ],
            quota: normalQuota,
            now: t0
        )
        XCTAssertTrue(poll0.leakingConnectionIDs.contains("leak-ai"))
        XCTAssertTrue(poll0.spikingAppBytes.isEmpty)
        XCTAssertEqual(poll0.events.count, 1)
        XCTAssertEqual(poll0.events.first?.isCritical, true)

        let poll1 = engine.evaluate(
            connections: [
                ProxyConnectionSample(
                    id: "old-chrome",
                    baseAppName: "Chrome",
                    host: "cdn.video.example",
                    processPath: "",
                    rawProcess: "Google Chrome",
                    lane: .proxy,
                    isRejected: false,
                    exitNode: "🇯🇵 Tokyo-04",
                    totalBytes: (900 + 320) * 1_048_576
                ),
                ProxyConnectionSample(
                    id: "new-chrome",
                    baseAppName: "Chrome",
                    host: "dl.assets.example",
                    processPath: "",
                    rawProcess: "Google Chrome",
                    lane: .proxy,
                    isRejected: false,
                    exitNode: "🇯🇵 Tokyo-04",
                    totalBytes: 210 * 1_048_576
                ),
                ProxyConnectionSample(
                    id: "direct-dl",
                    baseAppName: "Safari",
                    host: "mirror.example.org",
                    processPath: "",
                    rawProcess: "Safari",
                    lane: .direct,
                    isRejected: false,
                    exitNode: "DIRECT",
                    totalBytes: 1200 * 1_048_576
                )
            ],
            quota: normalQuota,
            now: t0.addingTimeInterval(60)
        )
        XCTAssertEqual(poll1.spikingAppBytes["Chrome"], 530 * 1_048_576)
        XCTAssertNil(poll1.spikingAppBytes["Safari"])
        XCTAssertEqual(poll1.events.count, 1)

        // When Dedicated Lane is disabled, high-risk AI traffic must NOT trigger leak alerts
        var twoLaneSettings = HUDSettings()
        twoLaneSettings.enableDedicatedLane = false
        twoLaneSettings.enableHighRiskGuard = true
        var twoLaneEngine = AlertGuardEngine(settings: twoLaneSettings)
        let twoLaneEval = twoLaneEngine.evaluate(
            connections: [
                ProxyConnectionSample(
                    id: "oai-2lane",
                    baseAppName: "ChatGPT",
                    host: "api.openai.com",
                    processPath: "",
                    rawProcess: "ChatGPT",
                    lane: .proxy,
                    isRejected: false,
                    exitNode: "🇯🇵 Tokyo-04",
                    totalBytes: 2048
                )
            ],
            quota: normalQuota,
            now: t0
        )
        XCTAssertTrue(twoLaneEval.leakingConnectionIDs.isEmpty)
        XCTAssertTrue(twoLaneEval.events.isEmpty)

        // Low quota + expiring soon
        normalQuota.totalBytes = 150 * 1_073_741_824
        normalQuota.uploadBytes = 0
        normalQuota.downloadBytes = 125 * 1_073_741_824
        normalQuota.expireDate = t0.addingTimeInterval(450 + 5 * 86_400)
        let poll3 = engine.evaluate(connections: [], quota: normalQuota, now: t0.addingTimeInterval(450))
        XCTAssertTrue(poll3.quotaStatus.isLowQuota)
        XCTAssertTrue(poll3.quotaStatus.isExpiringSoon)
        XCTAssertEqual(poll3.events.count, 2)
        XCTAssertTrue(poll3.events[0].title.contains("CloudSub"))

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("cvh-settings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = HUDSettingsStore(appSupportDir: tempDir)
        try store.save(settings)
        XCTAssertEqual(store.load(), settings)
        XCTAssertEqual(TrafficMonitorStore.sanitizeHighRiskKeyword("https://sub.example.com/api/v1/client/subscribe?token=secret123"), "sub.example.com")
    }

    // MARK: - 10. Universal Region-Aware Node Sorting & Unix Socket Proxy Select/Delay

    func testProxyNodeSorterRegionsInfoFilteringAndFastestCandidates() {
        let raw = [
            "剩余流量：200 GB",
            "🇭🇰 HongKong-01",
            "🇯🇵 Tokyo-01",
            "🇸🇬 Singapore-01",
            "🇯🇵 Tokyo-02 | Download x0.01",
            "🇯🇵 Free-JP-01",
            "🇺🇸 SiliconValley-01",
            "DIRECT",
            "REJECT"
        ]

        // Info nodes are excluded from regions and sorted candidate list
        let regions = ProxyNodeSorter.availableRegions(from: raw)
        XCTAssertEqual(regions, [.jp, .hk, .sg, .us])

        let sortedDefault = ProxyNodeSorter.sortCandidateNames(raw, currentNode: "🇯🇵 Tokyo-01")
        XCTAssertFalse(sortedDefault.contains("剩余流量：200 GB"))
        XCTAssertFalse(sortedDefault.contains("REJECT"))
        XCTAssertEqual(sortedDefault.first, "🇭🇰 HongKong-01")

        // Preferred region hoists matching paid nodes first
        let sortedJP = ProxyNodeSorter.sortCandidateNames(raw, currentNode: "🇯🇵 Tokyo-01", preferredRegion: .jp)
        XCTAssertEqual(sortedJP.prefix(3), ["🇯🇵 Tokyo-01", "🇯🇵 Tokyo-02 | Download x0.01", "🇯🇵 Free-JP-01"])

        // Offscreen current node gets hoisted to index 0
        let sortedUS = ProxyNodeSorter.sortCandidateNames(raw, currentNode: "🇺🇸 SiliconValley-01")
        XCTAssertEqual(sortedUS.first, "🇺🇸 SiliconValley-01")

        // Fastest candidates filter out free, download-only, info, DIRECT, REJECT
        XCTAssertEqual(
            ProxyNodeSorter.eligibleFastestCandidates(from: raw, region: .jp),
            ["🇯🇵 Tokyo-01"]
        )
        XCTAssertEqual(
            ProxyNodeSorter.eligibleFastestCandidates(from: raw, region: nil),
            ["🇭🇰 HongKong-01", "🇯🇵 Tokyo-01", "🇸🇬 Singapore-01", "🇺🇸 SiliconValley-01"]
        )
    }

    func testMihomoClientSelectProxyAndTestDelayOverUnixSocket() throws {
        let sockPath = "/tmp/cvh-test-\(UUID().uuidString.prefix(8)).sock"
        unlink(sockPath)
        defer { unlink(sockPath) }

        let serverFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(serverFD, 0)
        defer { Darwin.close(serverFD) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(sockPath.utf8CString)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for i in 0..<pathBytes.count {
                buf[i] = UInt8(bitPattern: pathBytes[i])
            }
        }
        let addrLen = socklen_t(MemoryLayout<sa_family_t>.size + pathBytes.count + 1)
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(serverFD, sa, addrLen)
            }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(serverFD, 4), 0)

        let ready = DispatchSemaphore(value: 0)
        final class RequestRecorder: @unchecked Sendable {
            var lines: [String] = []
            var bodies: [String] = []
        }
        let recorder = RequestRecorder()

        DispatchQueue.global().async {
            ready.signal()
            for idx in 0..<2 {
                let clientFD = Darwin.accept(serverFD, nil, nil)
                guard clientFD >= 0 else { break }
                var buf = [UInt8](repeating: 0, count: 8192)
                let n = Darwin.recv(clientFD, &buf, buf.count, 0)
                if n > 0, let req = String(bytes: buf[0..<n], encoding: .utf8) {
                    let parts = req.components(separatedBy: "\r\n\r\n")
                    let firstLine = parts.first?.components(separatedBy: "\r\n").first ?? ""
                    recorder.lines.append(firstLine)
                    recorder.bodies.append(parts.count > 1 ? parts[1] : "")
                }
                let resp: String
                if idx == 0 {
                    resp = "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n"
                } else {
                    resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\n\r\n{\"delay\":148}"
                }
                _ = resp.withCString { ptr in
                    Darwin.send(clientFD, ptr, resp.utf8.count, 0)
                }
                Darwin.close(clientFD)
            }
        }

        ready.wait()
        let client = MihomoClient(socketPath: sockPath)
        try client.selectProxy(group: "Proxy", nodeName: "🇯🇵 Tokyo-01").get()
        let delay = try client.testProxyDelay(nodeName: "🇯🇵 Tokyo-01", timeoutMs: 3000).get()

        XCTAssertEqual(delay, 148)
        XCTAssertEqual(recorder.lines.count, 2)
        XCTAssertTrue(recorder.lines[0].hasPrefix("PUT /proxies/Proxy"))
        XCTAssertTrue(recorder.bodies[0].contains("Tokyo-01"))
        XCTAssertTrue(recorder.lines[1].hasPrefix("GET /proxies/%F0%9F%87%AF%F0%9F%87%B5%20"))
        XCTAssertTrue(recorder.lines[1].contains("/delay?url="))
    }

    // MARK: - 11. Card Drag -> Micro-Pill Dock Position Sync

    func testCardDragAnchorCalculatorTracksSideCenterAndEdgeLimits() {
        let screen = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let visible = NSRect(x: 0, y: 0, width: 1512, height: 944)
        let pillH: CGFloat = 30

        let midLeftCard = NSRect(x: 120, y: 421, width: 296, height: 158)
        let a1 = CardDragAnchorCalculator.computeAnchor(cardFrame: midLeftCard, screenFrame: screen, visibleFrame: visible, pillHeight: pillH)
        XCTAssertTrue(a1.dockedLeft)
        let pillY1 = visible.minY + (visible.height - pillH) * a1.centerYRatio
        XCTAssertEqual(pillY1 + pillH / 2.0, midLeftCard.midY, accuracy: 0.01)

        let topRightCard = NSRect(x: 1180, y: visible.maxY - 158 - 10, width: 296, height: 158)
        let a2 = CardDragAnchorCalculator.computeAnchor(cardFrame: topRightCard, screenFrame: screen, visibleFrame: visible, pillHeight: pillH)
        XCTAssertFalse(a2.dockedLeft)
        let pillY2 = visible.minY + (visible.height - pillH) * a2.centerYRatio
        XCTAssertEqual(pillY2, visible.maxY - pillH - 18, accuracy: 0.01)

        let bottomRightCard = NSRect(x: 1180, y: visible.minY + 8, width: 296, height: 158)
        let a3 = CardDragAnchorCalculator.computeAnchor(cardFrame: bottomRightCard, screenFrame: screen, visibleFrame: visible, pillHeight: pillH)
        let pillY3 = visible.minY + (visible.height - pillH) * a3.centerYRatio
        XCTAssertEqual(pillY3, visible.minY + 18, accuracy: 0.01)
    }

    // MARK: - 12. Dedicated Proxy 30-Day Cycle Expiry & Auto-Rollover

    func testStaticIPExpiryWarningAndAutoRolloverCycle() {
        var settings = HUDSettings()
        settings.enableDedicatedLane = true
        settings.enableStaticIPExpiryAlert = true
        settings.staticIPCycleStartISO = "2026-01-10"
        settings.staticIPCycleDays = 30
        settings.staticIPWarningDays = 3
        settings.staticIPAutoRolloverIfAlive = true

        var engine = AlertGuardEngine(settings: settings)
        let cal = Calendar(identifier: .gregorian)
        let normalQuota = QuotaInfo(totalBytes: 500 * 1_073_741_824)

        let jan20 = AlertGuardEngine.parseISODate("2026-01-20", calendar: cal)!
        let r1 = engine.evaluateQuotaOnly(normalQuota, now: jan20)
        XCTAssertEqual(r1.status.staticIPStatus?.cycleEndISO, "2026-02-09")
        XCTAssertEqual(r1.status.staticIPStatus?.daysRemaining, 20)
        XCTAssertEqual(r1.status.staticIPStatus?.isWarningSoon, false)
        XCTAssertTrue(r1.events.isEmpty)

        let feb07 = AlertGuardEngine.parseISODate("2026-02-07", calendar: cal)!
        let r2 = engine.evaluateQuotaOnly(normalQuota, now: feb07)
        XCTAssertEqual(r2.status.staticIPStatus?.daysRemaining, 2)
        XCTAssertEqual(r2.status.staticIPStatus?.isWarningSoon, true)
        XCTAssertEqual(r2.events.count, 1)

        let feb10 = AlertGuardEngine.parseISODate("2026-02-10", calendar: cal)!
        let s3 = AlertGuardEngine.computeStaticIPStatus(settings: settings, now: feb10, calendar: cal)
        XCTAssertEqual(s3?.isExpired, true)
        XCTAssertEqual(s3?.needsAliveProbeForRollover, true)

        let nextStart = AlertGuardEngine.rolledOverCycleStartISO(
            currentStartISO: settings.staticIPCycleStartISO,
            cycleDays: 30,
            now: feb10,
            calendar: cal
        )
        XCTAssertEqual(nextStart, "2026-02-09")
    }

    // MARK: - 13. 2-Strike Health Tracker & Stability Hardening

    func testTwoStrikeHealthTrackerAndStabilityHardening() {
        let cal = Calendar(identifier: .gregorian)
        XCTAssertNil(AlertGuardEngine.parseISODate("2026-02-31", calendar: cal))
        XCTAssertNil(AlertGuardEngine.parseISODate("2025-02-29", calendar: cal))
        XCTAssertNotNil(AlertGuardEngine.parseISODate("2028-02-29", calendar: cal))

        let year2040 = AlertGuardEngine.parseISODate("2040-05-10", calendar: cal)!
        let rolledLong = AlertGuardEngine.rolledOverCycleStartISO(currentStartISO: "2026-01-10", cycleDays: 30, now: year2040, calendar: cal)
        XCTAssertNotNil(rolledLong)

        XCTAssertTrue(AlertGuardEngine.isStrictHighRiskDomain(host: "api.openai.com"))
        XCTAssertFalse(AlertGuardEngine.isStrictHighRiskDomain(host: "openai.com.evil.org"))
        XCTAssertFalse(AlertGuardEngine.isStrictHighRiskDomain(host: "myopenai.com"))

        XCTAssertTrue(AlertGuardEngine.isSafeAutoAppProcess(rawProcess: "ChatGPT", processPath: "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT"))
        XCTAssertFalse(AlertGuardEngine.isSafeAutoAppProcess(rawProcess: "python3", processPath: "/Users/alice/.venv/bin/python3"))
        XCTAssertFalse(AlertGuardEngine.isSafeAutoAppProcess(rawProcess: "node", processPath: "/Users/alice/.nvm/bin/node"))

        var tracker = StaticIPHealthTracker()
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let f1 = tracker.recordProbe(delayMs: nil, now: t0)
        XCTAssertFalse(f1.isUnhealthy)
        XCTAssertTrue(f1.shouldRetrySoon)
        XCTAssertFalse(f1.shouldNotifyOutage)

        let f2 = tracker.recordProbe(delayMs: nil, now: t0.addingTimeInterval(10))
        XCTAssertTrue(f2.isUnhealthy)
        XCTAssertTrue(f2.shouldNotifyOutage)

        let ok = tracker.recordProbe(delayMs: 145, now: t0.addingTimeInterval(130))
        XCTAssertFalse(ok.isUnhealthy)
        XCTAssertEqual(ok.latestLatencyMs, 145)

        _ = tracker.recordProbe(delayMs: nil, now: t0.addingTimeInterval(200))
        tracker.clearFailureStreak()
        XCTAssertEqual(tracker.consecutiveFailures, 0)
    }

    // MARK: - 14. Bilingual L10n & --demo CLI Argument Parsing

    func testBilingualLocalizationAndDemoLaunchOptions() {
        let prevLang = L10n.language
        defer { L10n.language = prevLang }

        L10n.language = .en
        XCTAssertFalse(L10n.isChinese)
        XCTAssertEqual(L10n.t("Direct", "直连"), "Direct")
        XCTAssertEqual(RouteLane.direct.title, "Direct")
        XCTAssertEqual(L10n.regionName(.jp), "JP")

        L10n.language = .zhHans
        XCTAssertTrue(L10n.isChinese)
        XCTAssertEqual(L10n.t("Direct", "直连"), "直连")
        XCTAssertEqual(RouteLane.direct.title, "直连")
        XCTAssertEqual(L10n.regionName(.jp), "日本")

        let parsed = DemoLaunchOptions.parse(arguments: [
            "ClashVergeHUD", "--demo", "--lang", "en", "--stage", "sim", "--mode", "2lane", "--appearance", "dark", "--pinned"
        ])
        XCTAssertTrue(parsed.enabled)
        XCTAssertEqual(parsed.language, .en)
        XCTAssertEqual(parsed.initialStage, .sim)
        XCTAssertFalse(parsed.threeLaneMode)
        XCTAssertEqual(parsed.appearance, "dark")
        XCTAssertTrue(parsed.pinned)

        let plain = DemoLaunchOptions.parse(arguments: ["ClashVergeHUD"])
        XCTAssertFalse(plain.enabled)
    }

    // MARK: - 15. Legacy Pre-v1.0 Provider Mount Compatibility

    func testLegacyMountedProviderNamesAndDynamicLoopbackAlias() throws {
        final class LegacyProviderMockAPI: MihomoRuleAPI, @unchecked Sendable {
            func fetchRuleProviders() -> Result<[String: MihomoRuleProvider], MihomoClientError> {
                .success([
                    "cvh-static": MihomoRuleProvider(name: "cvh-static", type: "Rule", vehicleType: "HTTP", behavior: "classical", ruleCount: 0, updatedAt: nil),
                    "cvh-legacyproxy": MihomoRuleProvider(name: "cvh-legacyproxy", type: "Rule", vehicleType: "HTTP", behavior: "classical", ruleCount: 0, updatedAt: nil),
                    "cvh-direct": MihomoRuleProvider(name: "cvh-direct", type: "Rule", vehicleType: "HTTP", behavior: "classical", ruleCount: 0, updatedAt: nil)
                ])
            }
            func reloadRuleProvider(name: String) -> Result<Void, MihomoClientError> { .success(()) }
            func closeConnection(id: String) -> Result<Void, MihomoClientError> { .success(()) }
        }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("cvh-legacy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let server = LoopbackRuleServer(port: 0)
        let manager = RuleOverrideManager(appSupportDir: tempDir, loopbackServer: server, mihomoAPI: LegacyProviderMockAPI())
        server.updatePayloads([.proxy: "payload:\n  - DOMAIN,example.org\n"])

        XCTAssertEqual(manager.checkMountStatus(scriptPath: nil), .ready)

        let aliasResp = String(data: server.buildHTTPResponse(for: Data("GET /rules/legacyproxy.yaml HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8)), encoding: .utf8)!
        XCTAssertTrue(aliasResp.contains("200 OK"))
        XCTAssertTrue(aliasResp.contains("DOMAIN,example.org"))

        let unknownResp = String(data: server.buildHTTPResponse(for: Data("GET /rules/nonexistent.yaml HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8)), encoding: .utf8)!
        XCTAssertTrue(unknownResp.contains("404 Not Found"))
    }

    // MARK: - 16. Adversarial Pre-Release Fixes (Stale Script, Legacy 404 Auto-Sync, URL-Test Fallback, Demo Isolation & Glass Wrapper)

    func testStaleMountedScriptDetectionLegacyAliasExtractionAnd404AutoSync() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("cvh-adv-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1) Legacy pre-v1.0 script synchronous alias extraction
        let legacyScript = tempDir.appendingPathComponent("legacy.js")
        try """
        function main(config) {
          // BEGIN CLASH_VERGE_HUD
          config["rule-providers"]["cvh-oldprovider"] = { url: "http://127.0.0.1:17899/rules/oldprovider.yaml" };
          // END CLASH_VERGE_HUD
          return config;
        }
        """.write(to: legacyScript, atomically: true, encoding: .utf8)
        XCTAssertEqual(RuleOverrideManager.extractLegacyProxyAliasPath(fromScriptAt: legacyScript.path), "/rules/oldprovider.yaml")

        // 2) 2-lane mount -> later enabling Dedicated Exit detects stale mounted script
        let v1Script = tempDir.appendingPathComponent("v1.js")
        let twoLanePatched = try RuleOverrideManager.injectFencedBlock(
            into: "function main(config) {\n  return config;\n}\n",
            mainGroupHint: "Proxy",
            dedicatedProxyName: "",
            blockDedicatedUDP: false
        )
        try twoLanePatched.write(to: v1Script, atomically: true, encoding: .utf8)
        XCTAssertNil(RuleOverrideManager.extractLegacyProxyAliasPath(fromScriptAt: v1Script.path))
        XCTAssertFalse(RuleOverrideManager.mountedScriptNeedsUpdate(
            scriptPath: v1Script.path,
            mainGroupHint: "Proxy",
            dedicatedProxyName: "",
            blockDedicatedUDP: false,
            enableDedicatedLane: false
        ))
        XCTAssertTrue(RuleOverrideManager.mountedScriptNeedsUpdate(
            scriptPath: v1Script.path,
            mainGroupHint: "Proxy",
            dedicatedProxyName: "Residential-JP",
            blockDedicatedUDP: true,
            enableDedicatedLane: true
        ))

        let threeLanePatched = try RuleOverrideManager.injectFencedBlock(
            into: twoLanePatched,
            mainGroupHint: "Proxy",
            dedicatedProxyName: "Residential-JP",
            blockDedicatedUDP: true
        )
        try threeLanePatched.write(to: v1Script, atomically: true, encoding: .utf8)
        XCTAssertFalse(RuleOverrideManager.mountedScriptNeedsUpdate(
            scriptPath: v1Script.path,
            mainGroupHint: "Proxy",
            dedicatedProxyName: "Residential-JP",
            blockDedicatedUDP: true,
            enableDedicatedLane: true
        ))

        // 3) url-test-only config (no select group) does not fall back to non-existent "PROXY"
        let jsOnlyAuto = try RuleOverrideManager.injectFencedBlock(
            into: "function main(config) {\n  return config;\n}\n",
            mainGroupHint: "",
            dedicatedProxyName: "",
            blockDedicatedUDP: false
        )
        XCTAssertFalse(jsOnlyAuto.contains("\"PROXY\""))

        // 4) commitMutation auto-syncs legacy provider names on 404 without false rollback
        final class Legacy404SyncMockAPI: MihomoRuleAPI, @unchecked Sendable {
            private let lock = NSLock()
            var reloadedNames: [String] = []
            var ruleCounts: [String: Int] = ["cvh-static": 0, "cvh-oldprovider": 0, "cvh-direct": 0]

            func fetchRuleProviders() -> Result<[String: MihomoRuleProvider], MihomoClientError> {
                lock.lock()
                defer { lock.unlock() }
                return .success(ruleCounts.mapValues {
                    MihomoRuleProvider(name: nil, type: "Rule", vehicleType: "HTTP", behavior: "classical", ruleCount: $0, updatedAt: nil)
                })
            }

            func reloadRuleProvider(name: String) -> Result<Void, MihomoClientError> {
                lock.lock()
                defer { lock.unlock() }
                reloadedNames.append(name)
                if ruleCounts[name] == nil {
                    return .failure(.httpStatus(404, "provider not found"))
                }
                ruleCounts[name] = 1
                return .success(())
            }

            func closeConnection(id: String) -> Result<Void, MihomoClientError> { .success(()) }
        }

        let api = Legacy404SyncMockAPI()
        let server = LoopbackRuleServer(port: 0)
        let manager = RuleOverrideManager(appSupportDir: tempDir, loopbackServer: server, mihomoAPI: api)
        let candidate = try RuleOverrideManager.buildRuleOverride(
            scope: .domain,
            host: "example.org",
            rawProcess: "",
            processPath: "",
            appDisplayName: "example.org",
            targetLane: .proxy
        ).get()
        let commitRes = manager.applyReroute(override: candidate, matchingConnectionIDs: [])
        switch commitRes {
        case .success:
            XCTAssertEqual(api.reloadedNames, ["cvh-proxy", "cvh-oldprovider"])
        case .failure(let err):
            XCTFail("Expected legacy 404 auto-sync to succeed, got: \(err)")
        }
    }

    @MainActor
    func testDemoModeIsolationAndDynamicGlassContainer() {
        let opts = DemoLaunchOptions(
            enabled: true,
            language: .en,
            initialStage: .drawer,
            threeLaneMode: false,
            appearance: "dark",
            pinned: true,
            snapshotDir: nil
        )
        let store = TrafficMonitorStore(demoOptions: opts)
        XCTAssertTrue(store.isDemoMode)
        XCTAssertTrue(store.dedicatedItems.isEmpty)

        // Toggling Dedicated Lane ON in --demo must immediately repopulate demo dedicated items
        XCTAssertTrue(store.updateSettings { $0.enableDedicatedLane = true })
        XCTAssertFalse(store.dedicatedItems.isEmpty)

        // Interactive demo actions stay strictly in memory
        store.restoreOriginalClashScript()
        XCTAssertEqual(store.mountStatus, .notMounted)
        store.enableOneClickReroute()
        XCTAssertEqual(store.mountStatus, .ready)
        store.refreshQuotaFromSubscriptionHeader()
        XCTAssertNotNil(store.feedbackToast)

        // Dynamic NSGlassEffectView / NSVisualEffectView wrapper constructs safely
        let dummy = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
        let container = WindowCoordinator.makeGlassContainer(hosting: dummy, width: 100, height: 40, radius: 12)
        XCTAssertEqual(container.frame.size, NSSize(width: 100, height: 40))
    }

    // MARK: - 17. Stage 2 Hardening: Post-Reload Race Sweep, Atomic Batch Commit, Retry/Verify & DOMAIN-SUFFIX Upgrade

    func testPostReloadRaceSweepAndAtomicBatchReroute() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("cvh-stage2-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let server = LoopbackRuleServer(port: 0)
        let mockAPI = MockMihomoRuleAPI()
        mockAPI.loopbackServer = server
        let manager = RuleOverrideManager(appSupportDir: tempDir, loopbackServer: server, mihomoAPI: mockAPI)

        func makeLiveConn(id: String, host: String, rule: String, payload: String) -> MihomoConnection {
            MihomoConnection(
                id: id,
                metadata: MihomoMetadata(
                    network: "tcp",
                    type: "HTTPS",
                    destinationIP: "203.0.113.10",
                    destinationPort: "443",
                    inboundPort: "7897",
                    inboundName: "mixed-in",
                    host: host,
                    process: "Chrome",
                    processPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
                    sniffHost: host
                ),
                upload: 100,
                download: 200,
                chains: ["Proxy"],
                rule: rule,
                rulePayload: payload
            )
        }

        // Simulate a leaking connection opened mid-reload ("race-conn") + a healthy post-reload connection ("already-routed")
        mockAPI.liveConnectionsAfterReload = [
            makeLiveConn(id: "race-conn", host: "a.googleapis.com", rule: "Match", payload: ""),
            makeLiveConn(id: "already-routed", host: "a.googleapis.com", rule: "RuleSet", payload: "cvh-dedicated"),
            makeLiveConn(id: "unrelated-conn", host: "example.org", rule: "Match", payload: "")
        ]

        let c1 = try RuleOverrideManager.buildRuleOverride(
            scope: .domain,
            host: "a.googleapis.com",
            rawProcess: "Chrome",
            processPath: "",
            appDisplayName: "Chrome",
            targetLane: .dedicated
        ).get()
        let c2 = try RuleOverrideManager.buildRuleOverride(
            scope: .domain,
            host: "b.youtube.com",
            rawProcess: "Chrome",
            processPath: "",
            appDisplayName: "Chrome",
            targetLane: .dedicated
        ).get()

        // Batch commit with duplicate c1: should reload cvh-dedicated only ONCE and kill pre-reload + race-conn only
        let summary = try manager.applyReroutes(
            overrides: [c1, c2, c1],
            matchingConnectionIDs: ["pre-conn-1"],
            laneLabel: "Dedicated"
        ).get()

        XCTAssertEqual(mockAPI.reloadedProviders, ["cvh-dedicated"])
        XCTAssertEqual(manager.overrides.count, 2)
        XCTAssertEqual(Set(mockAPI.closedConnectionIDs), Set(["pre-conn-1", "race-conn"]))
        XCTAssertEqual(summary.closedConnections, 2)
        XCTAssertFalse(mockAPI.closedConnectionIDs.contains("already-routed"))
        XCTAssertFalse(mockAPI.closedConnectionIDs.contains("unrelated-conn"))
    }

    func testAutoPullbackRetryTrackerBackoffVerificationAndPersistentFailure() {
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        var tracker = AutoPullbackRetryTracker()

        // Target A: heals cleanly on first attempt
        XCTAssertEqual(tracker.eligibility(for: "domain|a.google.com", now: t0), .allowed)
        tracker.recordAttemptStarted(targetID: "domain|a.google.com", displayLabel: "a.google.com", now: t0)
        tracker.markPendingVerification(targetID: "domain|a.google.com")
        XCTAssertEqual(tracker.eligibility(for: "domain|a.google.com", now: t0.addingTimeInterval(1)), .pendingVerification)

        let healedOutcome = tracker.verifyPending(activeLeakingTargetIDs: [], now: t0.addingTimeInterval(2))
        XCTAssertEqual(healedOutcome.verifiedHealedIDs, ["domain|a.google.com"])
        XCTAssertFalse(tracker.hasPersistentFailures)
        XCTAssertEqual(tracker.eligibility(for: "domain|a.google.com", now: t0.addingTimeInterval(2)), .allowed)

        // Target B: keeps leaking across 3 retries (15s -> 60s -> 300s) -> persistent red failure
        let idB = "domain|stubborn.openai.com"
        tracker.recordAttemptStarted(targetID: idB, displayLabel: "stubborn.openai.com", now: t0)
        tracker.markPendingVerification(targetID: idB)
        let v1 = tracker.verifyPending(activeLeakingTargetIDs: [idB], now: t0.addingTimeInterval(1))
        XCTAssertEqual(v1.stillLeakingWillRetryIDs, [idB])
        XCTAssertFalse(tracker.hasPersistentFailures)
        if case .inBackoff(let rem1) = tracker.eligibility(for: idB, now: t0.addingTimeInterval(5)) {
            XCTAssertEqual(rem1, 10, accuracy: 0.1)
        } else {
            XCTFail("Expected 15s backoff after attempt 1")
        }
        XCTAssertEqual(tracker.eligibility(for: idB, now: t0.addingTimeInterval(15)), .allowed)

        // Attempt 2 -> 60s backoff
        let t2 = t0.addingTimeInterval(15)
        tracker.recordAttemptStarted(targetID: idB, displayLabel: "stubborn.openai.com", now: t2)
        tracker.markPendingVerification(targetID: idB)
        let v2 = tracker.verifyPending(activeLeakingTargetIDs: [idB], now: t2.addingTimeInterval(2))
        XCTAssertEqual(v2.stillLeakingWillRetryIDs, [idB])
        if case .inBackoff(let rem2) = tracker.eligibility(for: idB, now: t2.addingTimeInterval(20)) {
            XCTAssertEqual(rem2, 40, accuracy: 0.1)
        } else {
            XCTFail("Expected 60s backoff after attempt 2")
        }
        XCTAssertEqual(tracker.eligibility(for: idB, now: t2.addingTimeInterval(60)), .allowed)

        // Attempt 3 -> exhausted + persistent failure
        let t3 = t2.addingTimeInterval(60)
        tracker.recordAttemptStarted(targetID: idB, displayLabel: "stubborn.openai.com", now: t3)
        tracker.markPendingVerification(targetID: idB)
        let v3 = tracker.verifyPending(activeLeakingTargetIDs: [idB], now: t3.addingTimeInterval(2))
        XCTAssertEqual(v3.persistentlyFailedIDs, [idB])
        XCTAssertTrue(tracker.hasPersistentFailures)
        XCTAssertEqual(tracker.primaryPersistentFailureLabel, "stubborn.openai.com")
        XCTAssertEqual(tracker.eligibility(for: idB, now: t3.addingTimeInterval(500)), .exhausted)
    }

    func testDomainSuffixAutoUpgradeAndPublicSuffixProtection() throws {
        let keywords = [
            "googleapis.com",
            "google.com",
            "aistudio.google.com",
            "google.co.jp",
            "co.jp",
            "com.cn",
            "com",
            "chatgpt.app"
        ]

        // Whitelist + public suffix safety checks
        XCTAssertEqual(AlertGuardEngine.safeHighRiskParentDomain(for: "foo.googleapis.com", keywords: keywords), "googleapis.com")
        XCTAssertEqual(AlertGuardEngine.safeHighRiskParentDomain(for: "ws.aistudio.google.com", keywords: keywords), "aistudio.google.com")
        XCTAssertEqual(AlertGuardEngine.safeHighRiskParentDomain(for: "mail.google.co.jp", keywords: keywords), "google.co.jp")
        XCTAssertNil(AlertGuardEngine.safeHighRiskParentDomain(for: "random.co.jp", keywords: keywords))
        XCTAssertNil(AlertGuardEngine.safeHighRiskParentDomain(for: "site.com.cn", keywords: keywords))
        XCTAssertNil(AlertGuardEngine.safeHighRiskParentDomain(for: "example.com", keywords: keywords))
        XCTAssertNil(AlertGuardEngine.safeHighRiskParentDomain(for: "sub.chatgpt.app", keywords: keywords))
        XCTAssertNil(AlertGuardEngine.safeHighRiskParentDomain(for: "203.0.113.10", keywords: keywords))

        // Single subdomain stays exact DOMAIN
        var observed: [String: Set<String>] = [:]
        let s1 = ProxyConnectionSample(
            id: "c1", baseAppName: "Chrome", host: "a.googleapis.com",
            processPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            rawProcess: "Google Chrome", lane: .proxy, isRejected: false, exitNode: "JP-01", totalBytes: 100
        )
        let res1 = TrafficMonitorStore.resolveAutoPullbackBatch(
            samples: [s1],
            keywords: keywords,
            tunExcludedRawCIDRs: [],
            currentOverrides: [],
            observedSubdomainsByParent: &observed
        )
        XCTAssertEqual(res1.candidateByConnectionID["c1"]?.matchType, .domain)
        XCTAssertEqual(res1.candidateByConnectionID["c1"]?.mihomoRuleLine, "DOMAIN,a.googleapis.com")

        // Second distinct subdomain triggers automatic DOMAIN-SUFFIX upgrade and prunes superseded exact DOMAIN rule
        let existingExact = try XCTUnwrap(res1.candidateByConnectionID["c1"])
        let s2 = ProxyConnectionSample(
            id: "c2", baseAppName: "Chrome", host: "b.googleapis.com",
            processPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            rawProcess: "Google Chrome", lane: .proxy, isRejected: false, exitNode: "JP-01", totalBytes: 100
        )
        let res2 = TrafficMonitorStore.resolveAutoPullbackBatch(
            samples: [s2],
            keywords: keywords,
            tunExcludedRawCIDRs: [],
            currentOverrides: [existingExact],
            observedSubdomainsByParent: &observed
        )
        let upgraded = try XCTUnwrap(res2.candidateByConnectionID["c2"])
        XCTAssertEqual(upgraded.matchType, .domainSuffix)
        XCTAssertEqual(upgraded.mihomoRuleLine, "DOMAIN-SUFFIX,googleapis.com")

        let (merged, affected) = RuleOverrideManager.upsertBatch([upgraded], into: [existingExact])
        XCTAssertEqual(affected, [.dedicated])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.matchType, .domainSuffix)
        XCTAssertEqual(merged.first?.value, "googleapis.com")
    }

    // MARK: - 18. Stage 3 Hardening: Guard Degraded Red, Fail-Closed Kill, Exit IP Drift & Settings Compatibility

    func testGuardDegradedStrictKillExitIPDriftAndSettingsCompatibility() throws {
        // 1) Guard degraded detection
        XCTAssertFalse(TrafficMonitorStore.computeGuardDegraded(
            enableDedicatedLane: true, enableHighRiskGuard: true, isConnected: false, mountStatus: .notMounted, hasCompletedInitialCheck: false
        ))
        XCTAssertTrue(TrafficMonitorStore.computeGuardDegraded(
            enableDedicatedLane: true, enableHighRiskGuard: true, isConnected: false, mountStatus: .ready, hasCompletedInitialCheck: true
        ))
        XCTAssertTrue(TrafficMonitorStore.computeGuardDegraded(
            enableDedicatedLane: true, enableHighRiskGuard: true, isConnected: true, mountStatus: .mountedPendingReload, hasCompletedInitialCheck: true
        ))
        XCTAssertFalse(TrafficMonitorStore.computeGuardDegraded(
            enableDedicatedLane: true, enableHighRiskGuard: true, isConnected: true, mountStatus: .ready, hasCompletedInitialCheck: true
        ))
        XCTAssertFalse(TrafficMonitorStore.computeGuardDegraded(
            enableDedicatedLane: true, enableHighRiskGuard: false, isConnected: false, mountStatus: .notMounted, hasCompletedInitialCheck: true
        ))

        // 2) Pill alert priority: leak > ipDrift > guardDegraded > staticDown > quotaAmber > none
        XCTAssertEqual(HandleAlertMode.resolve(hasActiveLeak: true, isExitIPDrifted: true, isGuardDegraded: true, isStaticIPUnhealthy: true, hasAmberWarning: true), .leakRed)
        XCTAssertEqual(HandleAlertMode.resolve(hasActiveLeak: false, hasPersistentAutoHealFailure: true, isExitIPDrifted: true), .leakRed)
        XCTAssertEqual(HandleAlertMode.resolve(hasActiveLeak: false, isExitIPDrifted: true, isGuardDegraded: true), .ipDriftRed)
        XCTAssertEqual(HandleAlertMode.resolve(hasActiveLeak: false, isExitIPDrifted: false, isGuardDegraded: true, isStaticIPUnhealthy: true), .guardDegradedRed)
        XCTAssertEqual(HandleAlertMode.resolve(hasActiveLeak: false, isStaticIPUnhealthy: true, hasAmberWarning: true), .staticDownRed)
        XCTAssertEqual(HandleAlertMode.resolve(hasActiveLeak: false, hasAmberWarning: true), .quotaAmber)
        XCTAssertTrue(HandleAlertMode.ipDriftRed.isCritical)
        XCTAssertTrue(HandleAlertMode.guardDegradedRed.isCritical)

        // 3) Fail-closed strict kill selection
        let killed = AlertGuardEngine.selectStrictKillConnectionIDs(
            leakingConnectionIDs: ["c1", "c2", "c3"],
            scheduledAutoPullbackConnectionIDs: ["c2"],
            guardActive: true,
            strictKillEnabled: true
        )
        XCTAssertEqual(killed, ["c1", "c3"])
        XCTAssertTrue(AlertGuardEngine.selectStrictKillConnectionIDs(
            leakingConnectionIDs: ["c1"],
            scheduledAutoPullbackConnectionIDs: [],
            guardActive: true,
            strictKillEnabled: false
        ).isEmpty)

        // 3b) Exit-IP drift fail-closed kill selection (exempts HUD self-probe only)
        let driftSamples: [ProxyConnectionSample] = [
            ProxyConnectionSample(id: "d1", baseAppName: "Gemini", host: "www.googleapis.com", processPath: "/Applications/Gemini.app/Contents/MacOS/Gemini", rawProcess: "Gemini", lane: .dedicated, isRejected: false, exitNode: "Gemini-Static-JP", totalBytes: 100),
            ProxyConnectionSample(id: "d2", baseAppName: "ClashVergeHUD", host: "api.ipify.org", processPath: "/Applications/ClashVergeHUD.app/Contents/MacOS/ClashVergeHUD", rawProcess: "ClashVergeHUD", lane: .dedicated, isRejected: false, exitNode: "Gemini-Static-JP", totalBytes: 50),
            ProxyConnectionSample(id: "d3", baseAppName: "Unknown", host: "ifconfig.me", processPath: "", rawProcess: "", lane: .dedicated, isRejected: false, exitNode: "Gemini-Static-JP", totalBytes: 50),
            ProxyConnectionSample(id: "d4", baseAppName: "Google Chrome", host: "api.ipify.org", processPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", rawProcess: "Google Chrome", lane: .dedicated, isRejected: false, exitNode: "Gemini-Static-JP", totalBytes: 50),
            ProxyConnectionSample(id: "d5", baseAppName: "Gemini", host: "www.googleapis.com", processPath: "/Applications/Gemini.app/Contents/MacOS/Gemini", rawProcess: "Gemini", lane: .dedicated, isRejected: true, exitNode: "REJECT", totalBytes: 0),
            ProxyConnectionSample(id: "d6", baseAppName: "Safari", host: "example.com", processPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app/Contents/MacOS/Safari", rawProcess: "Safari", lane: .proxy, isRejected: false, exitNode: "JP-01", totalBytes: 100)
        ]
        XCTAssertEqual(
            AlertGuardEngine.selectDriftKillConnectionIDs(samples: driftSamples, driftKillActive: true),
            ["d1", "d4"]
        )
        XCTAssertTrue(
            AlertGuardEngine.selectDriftKillConnectionIDs(samples: driftSamples, driftKillActive: false).isEmpty
        )

        // 4) Exit IP drift checker parsing, IPv4/IPv6 validation, and drift verdict
        XCTAssertEqual(
            ExitIPDriftChecker.parseProxyEndpoint("http://127.0.0.1:17897"),
            ParsedProxyEndpoint(scheme: .http, host: "127.0.0.1", port: 17897)
        )
        XCTAssertEqual(
            ExitIPDriftChecker.parseProxyEndpoint("socks5://127.0.0.1:17897"),
            ParsedProxyEndpoint(scheme: .socks5, host: "127.0.0.1", port: 17897)
        )
        XCTAssertEqual(
            ExitIPDriftChecker.parseProxyEndpoint("127.0.0.1:17897"),
            ParsedProxyEndpoint(scheme: .http, host: "127.0.0.1", port: 17897)
        )
        XCTAssertNil(ExitIPDriftChecker.parseProxyEndpoint("ftp://127.0.0.1:21"))
        XCTAssertNil(ExitIPDriftChecker.parseProxyEndpoint("http://127.0.0.1:99999"))
        XCTAssertNil(ExitIPDriftChecker.parseProxyEndpoint("http://user:pass@127.0.0.1:7890"))

        XCTAssertEqual(ExitIPDriftChecker.normalizeValidIP(" 203.0.113.10\n"), "203.0.113.10")
        XCTAssertEqual(ExitIPDriftChecker.normalizeValidIP("2001:0db8:0000::1"), "2001:db8::1")
        XCTAssertNil(ExitIPDriftChecker.normalizeValidIP("<html>502 Bad Gateway</html>"))
        XCTAssertNil(ExitIPDriftChecker.normalizeValidIP("203.0.113.10/32"))

        XCTAssertEqual(ExitIPDriftChecker.evaluate(expectedRaw: "203.0.113.10", detectedRaw: "203.0.113.10\n"), .matched(ip: "203.0.113.10"))
        XCTAssertEqual(ExitIPDriftChecker.evaluate(expectedRaw: "203.0.113.10", detectedRaw: "198.51.100.20"), .drifted(expected: "203.0.113.10", actual: "198.51.100.20"))
        XCTAssertEqual(ExitIPDriftChecker.evaluate(expectedRaw: "203.0.113.10", detectedRaw: nil), .probeFailed)
        XCTAssertFalse(ExitIPDriftChecker.evaluate(expectedRaw: "203.0.113.10", detectedRaw: "bad-html").isDrifted)
        XCTAssertEqual(ExitIPDriftChecker.evaluate(expectedRaw: "", detectedRaw: "203.0.113.10"), .unconfigured)

        // 5) Backward-compatible settings.json deserialization (older v2 JSON missing new hardening fields)
        let oldV2JSON = Data(#"{"settingsSchemaVersion":2,"enableDedicatedLane":true,"enableHighRiskGuard":true,"autoPullbackHighRiskLeaks":true}"#.utf8)
        let decoded = try JSONDecoder().decode(HUDSettings.self, from: oldV2JSON)
        XCTAssertTrue(decoded.strictKillUnresolvedLeaks)
        XCTAssertFalse(decoded.enableExitIPDriftCheck)
        XCTAssertEqual(decoded.expectedDedicatedExitIP, "")
        XCTAssertEqual(decoded.dedicatedExitProbeProxy, "")
    }
}
