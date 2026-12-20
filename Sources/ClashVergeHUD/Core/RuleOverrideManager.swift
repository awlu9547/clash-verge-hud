import Foundation
import JavaScriptCore

// MARK: - Rule Override Domain Models

enum OverrideMatchType: String, Codable, Sendable, Equatable {
    case domain
    case domainSuffix
    case ipCIDR
    case processPathRegex
    case processName

    var badgeText: String {
        switch self {
        case .domain: return L10n.t("Exact Domain", "精确域名")
        case .domainSuffix: return L10n.t("Domain Suffix", "域名后缀")
        case .ipCIDR: return L10n.t("IP Address", "IP 地址")
        case .processPathRegex: return L10n.t("App Bundle", "软件路径")
        case .processName: return L10n.t("Process Name", "进程名")
        }
    }
}

enum RerouteScope: String, Sendable {
    case domain
    case app
}

struct RuleOverride: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let matchType: OverrideMatchType
    let value: String
    let displayLabel: String
    var lane: RouteLane
    let createdAt: Date
    var updatedAt: Date

    var mihomoRuleLine: String {
        switch matchType {
        case .domain:
            return "DOMAIN,\(value)"
        case .domainSuffix:
            return "DOMAIN-SUFFIX,\(value)"
        case .ipCIDR:
            if value.contains(":") {
                let cidr = value.contains("/") ? value : "\(value)/128"
                return "IP-CIDR6,\(cidr),no-resolve"
            } else {
                let cidr = value.contains("/") ? value : "\(value)/32"
                return "IP-CIDR,\(cidr),no-resolve"
            }
        case .processPathRegex:
            return "PROCESS-PATH-REGEX,\(value)"
        case .processName:
            return "PROCESS-NAME,\(value)"
        }
    }

    static func canonicalID(matchType: OverrideMatchType, normalizedValue: String) -> String {
        "\(matchType.rawValue)|\(normalizedValue)"
    }

    func matches(host: String, rawProcess: String, processPath: String) -> Bool {
        switch matchType {
        case .domain:
            return host.caseInsensitiveCompare(value) == .orderedSame
        case .domainSuffix:
            let h = host.lowercased()
            let v = value.lowercased()
            return h == v || h.hasSuffix("." + v)
        case .ipCIDR:
            let ip = value.split(separator: "/", maxSplits: 1).first.map(String.init) ?? value
            return host.caseInsensitiveCompare(ip) == .orderedSame
                || ClashConfigReader.isIPv4(host, containedInAnyCIDR: [value])
        case .processPathRegex:
            if let regex = try? NSRegularExpression(pattern: value, options: [.caseInsensitive]) {
                let ns = processPath as NSString
                return regex.firstMatch(in: processPath, range: NSRange(location: 0, length: ns.length)) != nil
            }
            return false
        case .processName:
            return rawProcess.caseInsensitiveCompare(value) == .orderedSame
        }
    }
}

enum RuleMountStatus: Equatable, Sendable {
    case notMounted
    case mountedPendingReload
    case ready
}

struct RerouteCommitSummary: Sendable {
    let description: String
    let elapsedMs: Int
    let closedConnections: Int
}

struct UndoSnapshot: Sendable {
    let previousRules: [RuleOverride]
    let affectedLanes: Set<RouteLane>
    let targetOverrides: [RuleOverride]
    let description: String
}

enum RerouteError: Error, LocalizedError, Sendable {
    case dedicatedListenerUnsupported(String)
    case tunBypassUnsupported(String)
    case missingTargetIdentity(String)
    case scriptPathNotFound
    case providersNotReady
    case loopbackNotListening(String)
    case persistFailed(String)
    case reloadFailed(String)
    case verifyCountMismatch(provider: String, expected: Int, actual: Int?)
    case scriptPatchFailed(String)
    case scriptValidationFailed(String)
    case nothingToUndo

    var errorDescription: String? {
        switch self {
        case .dedicatedListenerUnsupported(let name):
            return L10n.t(
                "This connection uses local listener (\(name)) and bypasses routing rules.",
                "该连接走了本地专属监听端口（\(name)），不经过分流规则引擎，无法仅靠改规则切走。"
            )
        case .tunBypassUnsupported(let host):
            return L10n.t(
                "\(host) is in TUN route-exclude-address (always DIRECT).",
                "\(host) 属于 TUN 底层路由排除网段（始终直连），不经过 Clash 规则引擎。"
            )
        case .missingTargetIdentity(let reason):
            return reason
        case .scriptPathNotFound:
            return L10n.t(
                "No Clash Verge enhance script found (profile script or global Script.js).",
                "未在 Clash Verge 配置目录中找到可挂载的增强脚本（单配置脚本或全局 Script.js）。"
            )
        case .providersNotReady:
            return L10n.t(
                "Hot-reroute providers not loaded yet. Click Enable and reload profile in Clash Verge once.",
                "一键改分流规则集尚未在 Clash 内核中生效，请先点「启用一键热改分流」并在 Clash Verge 里刷新一次配置。"
            )
        case .loopbackNotListening(let reason):
            return L10n.t("Local rule server 127.0.0.1:17899 unavailable: \(reason)", "本地规则服务 127.0.0.1:17899 未就绪：\(reason)")
        case .persistFailed(let detail):
            return L10n.t("Failed saving rules (aborted): \(detail)", "写入本地规则文件失败（已放弃变更）：\(detail)")
        case .reloadFailed(let detail):
            return L10n.t("Clash hot-reload failed (rolled back): \(detail)", "通知 Clash 内核热重载失败（已自动回滚）：\(detail)")
        case .verifyCountMismatch(let provider, let expected, let actual):
            let got = actual.map(String.init) ?? L10n.t("missing", "未找到")
            return L10n.t(
                "Verification mismatch (\(provider): expected \(expected), got \(got)); rolled back.",
                "二次核验失败（\(provider) 期望 \(expected) 条，内核返回 \(got) 条），已自动回滚确保不出现假成功。"
            )
        case .scriptPatchFailed(let detail):
            return L10n.t("Failed patching enhance script (unchanged): \(detail)", "修改增强脚本失败（未写入任何改动）：\(detail)")
        case .scriptValidationFailed(let detail):
            return L10n.t("Script validation failed (write blocked): \(detail)", "新脚本未通过语法与试运行校验（已阻止写入）：\(detail)")
        case .nothingToUndo:
            return L10n.t("Nothing to undo.", "当前没有可撤销的分流改动。")
        }
    }
}

// MARK: - Rule Override Manager (Storage + Loopback Sync + Mihomo Hot Reload + Backup/Restore)

final class RuleOverrideManager: @unchecked Sendable {
    static let beginMarker = "// BEGIN CLASH_VERGE_HUD"
    static let endMarker = "// END CLASH_VERGE_HUD"

    let appSupportDir: URL
    let rulesFileURL: URL
    let backupsDirURL: URL
    let loopbackServer: LoopbackRuleServer
    let mihomoAPI: any MihomoRuleAPI

    private let lock = NSLock()
    private var _overrides: [RuleOverride] = []
    private var _undoStack: [UndoSnapshot] = []
    private var _activeProviderNames: [RouteLane: String] = [
        .dedicated: RouteLane.dedicated.providerName,
        .proxy: RouteLane.proxy.providerName,
        .direct: RouteLane.direct.providerName
    ]
    private let maxUndoDepth = 30

    var overrides: [RuleOverride] {
        lock.lock()
        defer { lock.unlock() }
        return _overrides
    }

    var canUndo: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !_undoStack.isEmpty
    }

    var latestUndoDescription: String? {
        lock.lock()
        defer { lock.unlock() }
        return _undoStack.last?.description
    }

    func activeProviderName(for lane: RouteLane) -> String {
        lock.lock()
        defer { lock.unlock() }
        return _activeProviderNames[lane] ?? lane.providerName
    }

    init(
        appSupportDir: URL = RuleOverrideManager.defaultAppSupportDir(),
        loopbackServer: LoopbackRuleServer,
        mihomoAPI: any MihomoRuleAPI
    ) {
        self.appSupportDir = appSupportDir
        self.rulesFileURL = appSupportDir.appendingPathComponent("rules.json")
        self.backupsDirURL = appSupportDir.appendingPathComponent("backups", isDirectory: true)
        self.loopbackServer = loopbackServer
        self.mihomoAPI = mihomoAPI

        loadFromDisk()
        syncPayloadsToLoopbackServer(for: self.overrides)
    }

    static func defaultAppSupportDir() -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/Application Support/ClashVergeHUD", isDirectory: true)
    }

    // MARK: - Pure Helpers (Unit-Tested)

    static func renderYAML(for overrides: [RuleOverride], lane: RouteLane) -> String {
        let lines = overrides.filter { $0.lane == lane }.map(\.mihomoRuleLine)
        if lines.isEmpty {
            return "payload: []\n"
        }
        var out = "payload:\n"
        for line in lines {
            let escaped = line.replacingOccurrences(of: "'", with: "''")
            out += "  - '\(escaped)'\n"
        }
        return out
    }

    static func buildRuleOverride(
        scope: RerouteScope,
        host: String,
        rawProcess: String,
        processPath: String,
        appDisplayName: String,
        targetLane: RouteLane,
        now: Date = Date()
    ) -> Result<RuleOverride, RerouteError> {
        switch scope {
        case .domain:
            let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !cleanHost.isEmpty, cleanHost != "未知目标", cleanHost.lowercased() != "unknown", cleanHost.lowercased() != "unknown host" else {
                return .failure(.missingTargetIdentity(L10n.t("No domain or IP available for this connection.", "该连接没有可用的域名或 IP，无法按地址分流。")))
            }
            if isIPAddress(cleanHost) {
                let normalized = cleanHost.contains("/")
                    ? cleanHost
                    : (cleanHost.contains(":") ? "\(cleanHost)/128" : "\(cleanHost)/32")
                let id = RuleOverride.canonicalID(matchType: .ipCIDR, normalizedValue: normalized)
                return .success(RuleOverride(
                    id: id,
                    matchType: .ipCIDR,
                    value: normalized,
                    displayLabel: cleanHost,
                    lane: targetLane,
                    createdAt: now,
                    updatedAt: now
                ))
            } else {
                let id = RuleOverride.canonicalID(matchType: .domain, normalizedValue: cleanHost)
                return .success(RuleOverride(
                    id: id,
                    matchType: .domain,
                    value: cleanHost,
                    displayLabel: cleanHost,
                    lane: targetLane,
                    createdAt: now,
                    updatedAt: now
                ))
            }

        case .app:
            let cleanAppLabel = appDisplayName.components(separatedBy: " · ").first ?? appDisplayName
            if let bundlePath = extractAppBundlePath(from: processPath) {
                let escaped = escapeRegex(bundlePath)
                let regexValue = "^\(escaped)/"
                let id = RuleOverride.canonicalID(matchType: .processPathRegex, normalizedValue: regexValue.lowercased())
                return .success(RuleOverride(
                    id: id,
                    matchType: .processPathRegex,
                    value: regexValue,
                    displayLabel: cleanAppLabel.isEmpty ? URL(fileURLWithPath: bundlePath).deletingPathExtension().lastPathComponent : cleanAppLabel,
                    lane: targetLane,
                    createdAt: now,
                    updatedAt: now
                ))
            }
            let proc = rawProcess.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !proc.isEmpty else {
                return .failure(.missingTargetIdentity(L10n.t("No process metadata available; use Host Only instead.", "该连接未上报进程名或软件路径，请切换为「仅此地址」分流。")))
            }
            let id = RuleOverride.canonicalID(matchType: .processName, normalizedValue: proc.lowercased())
            return .success(RuleOverride(
                id: id,
                matchType: .processName,
                value: proc,
                displayLabel: cleanAppLabel.isEmpty ? proc : cleanAppLabel,
                lane: targetLane,
                createdAt: now,
                updatedAt: now
            ))
        }
    }

    static func buildDomainSuffixOverride(
        parentDomain: String,
        targetLane: RouteLane,
        now: Date = Date()
    ) -> Result<RuleOverride, RerouteError> {
        let clean = parentDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty, clean.contains("."), !isIPAddress(clean) else {
            return .failure(.missingTargetIdentity(L10n.t("Invalid domain suffix for rerouting.", "无效的域名后缀，无法生成分流规则。")))
        }
        let id = RuleOverride.canonicalID(matchType: .domainSuffix, normalizedValue: clean)
        return .success(RuleOverride(
            id: id,
            matchType: .domainSuffix,
            value: clean,
            displayLabel: "*.\(clean)",
            lane: targetLane,
            createdAt: now,
            updatedAt: now
        ))
    }

    /// Deduplicates by canonical ID so the same target can never appear in two lanes simultaneously.
    static func upsert(
        _ candidate: RuleOverride,
        into list: [RuleOverride]
    ) -> (updated: [RuleOverride], affectedLanes: Set<RouteLane>, previousLane: RouteLane?) {
        var next = list
        var affected: Set<RouteLane> = [candidate.lane]
        var previousLane: RouteLane? = nil

        if let idx = next.firstIndex(where: { $0.id == candidate.id }) {
            let old = next.remove(at: idx)
            previousLane = old.lane
            affected.insert(old.lane)
            let merged = RuleOverride(
                id: old.id,
                matchType: candidate.matchType,
                value: candidate.value,
                displayLabel: candidate.displayLabel,
                lane: candidate.lane,
                createdAt: old.createdAt,
                updatedAt: candidate.updatedAt
            )
            next.insert(merged, at: 0)
        } else {
            next.insert(candidate, at: 0)
        }

        // When adding a DOMAIN-SUFFIX rule, prune redundant exact DOMAIN rules on the same lane
        // already covered by this suffix so rules.json stays clean.
        if candidate.matchType == .domainSuffix {
            let suffix = candidate.value.lowercased()
            next.removeAll { existing in
                existing.id != candidate.id
                    && existing.lane == candidate.lane
                    && existing.matchType == .domain
                    && (existing.value.lowercased() == suffix || existing.value.lowercased().hasSuffix("." + suffix))
            }
        }
        return (next, affected, previousLane)
    }

    /// Atomically applies multiple overrides into `list`, deduplicating by ID and pruning
    /// exact-domain rules superseded by any inserted `DOMAIN-SUFFIX` rule on the same lane.
    static func upsertBatch(
        _ candidates: [RuleOverride],
        into list: [RuleOverride]
    ) -> (updated: [RuleOverride], affectedLanes: Set<RouteLane>) {
        var deduped: [RuleOverride] = []
        var seenIDs = Set<String>()
        for candidate in candidates {
            if seenIDs.insert(candidate.id).inserted {
                deduped.append(candidate)
            }
        }
        var next = list
        var affected = Set<RouteLane>()
        for candidate in deduped {
            let res = upsert(candidate, into: next)
            next = res.updated
            affected.formUnion(res.affectedLanes)
        }
        return (next, affected)
    }

    static func remove(
        id: String,
        from list: [RuleOverride]
    ) -> (updated: [RuleOverride], removed: RuleOverride?) {
        var next = list
        guard let idx = next.firstIndex(where: { $0.id == id }) else {
            return (list, nil)
        }
        let removed = next.remove(at: idx)
        return (next, removed)
    }

    static func diffAffectedLanes(from oldList: [RuleOverride], to newList: [RuleOverride]) -> Set<RouteLane> {
        var lanes = Set<RouteLane>()
        for lane in RouteLane.allCases {
            let oldLines = oldList.filter { $0.lane == lane }.map(\.mihomoRuleLine)
            let newLines = newList.filter { $0.lane == lane }.map(\.mihomoRuleLine)
            if oldLines != newLines {
                lanes.insert(lane)
            }
        }
        return lanes
    }

    // MARK: - Live Mount Status Detection (Canonical + Legacy Compatibility)

    func checkMountStatus(scriptPath: String?) -> RuleMountStatus {
        let providersLoaded: Bool
        switch mihomoAPI.fetchRuleProviders() {
        case .success(let providers):
            if providers[RouteLane.dedicated.providerName] != nil
                && providers[RouteLane.proxy.providerName] != nil
                && providers[RouteLane.direct.providerName] != nil {
                lock.lock()
                _activeProviderNames = [
                    .dedicated: RouteLane.dedicated.providerName,
                    .proxy: RouteLane.proxy.providerName,
                    .direct: RouteLane.direct.providerName
                ]
                lock.unlock()
                loopbackServer.setLegacyProxyAliasPath(nil)
                providersLoaded = true
            } else if providers["cvh-static"] != nil
                && providers["cvh-direct"] != nil,
                let legacyProxyProvider = providers.keys.sorted().first(where: {
                    $0.hasPrefix("cvh-")
                        && $0 != "cvh-static"
                        && $0 != "cvh-direct"
                        && $0 != "cvh-dedicated"
                }) {
                // Backward compatibility for pre-v1.0 mounted scripts before user re-mounts.
                lock.lock()
                _activeProviderNames = [
                    .dedicated: "cvh-static",
                    .proxy: legacyProxyProvider,
                    .direct: "cvh-direct"
                ]
                lock.unlock()
                let slug = String(legacyProxyProvider.dropFirst("cvh-".count))
                loopbackServer.setLegacyProxyAliasPath("/rules/\(slug).yaml")
                providersLoaded = true
            } else {
                providersLoaded = false
            }
        case .failure:
            providersLoaded = false
        }
        if providersLoaded {
            return .ready
        }
        if let sp = scriptPath,
           let text = try? String(contentsOfFile: sp, encoding: .utf8),
           Self.containsFencedBlock(text) {
            return .mountedPendingReload
        }
        return .notMounted
    }

    // MARK: - Enhance Script Injection / Restoration (With Mandatory Backups & Validation)

    static func containsFencedBlock(_ scriptContent: String) -> Bool {
        scriptContent.contains(beginMarker) && scriptContent.contains(endMarker)
    }

    /// Synchronously extracts any legacy pre-v1.0 proxy rule URL (`/rules/<slug>.yaml`) inside a mounted fenced block
    /// so `LoopbackRuleServer` can register the alias before listening (avoiding any startup 404 window).
    static func extractLegacyProxyAliasPath(fromScriptAt scriptPath: String?) -> String? {
        guard let scriptPath,
              let content = try? String(contentsOfFile: scriptPath, encoding: .utf8),
              let start = content.range(of: beginMarker),
              let end = content.range(of: endMarker, range: start.upperBound..<content.endIndex) else {
            return nil
        }
        let block = String(content[start.lowerBound..<end.upperBound])
        guard let regex = try? NSRegularExpression(pattern: #"127\.0\.0\.1:\d+/rules/([A-Za-z0-9_-]+)\.yaml"#) else {
            return nil
        }
        let ns = block as NSString
        for match in regex.matches(in: block, range: NSRange(location: 0, length: ns.length)) {
            let slug = ns.substring(with: match.range(at: 1))
            if slug != "dedicated" && slug != "static" && slug != "direct" && slug != "proxy" {
                return "/rules/\(slug).yaml"
            }
        }
        return nil
    }

    /// Detects whether a mounted v1 fenced block is stale relative to current settings
    /// (for example: user originally mounted in 2-lane mode and later enabled Dedicated Exit or changed proxy/UDP settings).
    static func mountedScriptNeedsUpdate(
        scriptPath: String?,
        mainGroupHint: String,
        dedicatedProxyName: String,
        blockDedicatedUDP: Bool,
        enableDedicatedLane: Bool
    ) -> Bool {
        guard let scriptPath,
              let content = try? String(contentsOfFile: scriptPath, encoding: .utf8),
              let start = content.range(of: beginMarker),
              let end = content.range(of: endMarker, range: start.upperBound..<content.endIndex) else {
            return false
        }
        let block = String(content[start.lowerBound..<end.upperBound])
        // Legacy pre-v1.0 blocks don't contain `cvhDedicatedHint`; leave them untouched unless user explicitly re-mounts.
        guard block.contains("const cvhDedicatedHint =") else {
            return false
        }

        let expectedDedicatedLine = "const cvhDedicatedHint = \(jsStringLiteral(enableDedicatedLane ? dedicatedProxyName : ""));"
        if !block.contains(expectedDedicatedLine) {
            return true
        }
        if !mainGroupHint.isEmpty {
            let expectedGroupLine = "const cvhHintGroup = \(jsStringLiteral(mainGroupHint));"
            if !block.contains(expectedGroupLine) {
                return true
            }
        }
        let hasUDPBlock = block.contains("AND,((RULE-SET,cvh-dedicated),(NETWORK,UDP)),REJECT")
        let shouldBlockUDP = enableDedicatedLane && blockDedicatedUDP
        if hasUDPBlock != shouldBlockUDP {
            return true
        }
        return false
    }

    private static func jsStringLiteral(_ value: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [value]),
           let arr = String(data: data, encoding: .utf8),
           arr.hasPrefix("["), arr.hasSuffix("]") {
            return String(arr.dropFirst().dropLast())
        }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    static func fencedJSBlock(
        port: UInt16 = LoopbackRuleServer.defaultPort,
        mainGroupHint: String = "",
        dedicatedProxyName: String = "",
        blockDedicatedUDP: Bool = true
    ) -> String {
        let groupHintJS = jsStringLiteral(mainGroupHint)
        let dedicatedHintJS = jsStringLiteral(dedicatedProxyName)
        let udpRuleLine = blockDedicatedUDP
            ? "\n            \"AND,((RULE-SET,cvh-dedicated),(NETWORK,UDP)),REJECT\","
            : ""

        return """
          \(beginMarker)
          // Managed by ClashVergeHUD (127.0.0.1:\(port)). Remove or restore anytime in ClashVergeHUD.
          const cvhGroups = Array.isArray(config["proxy-groups"]) ? config["proxy-groups"] : [];
          const cvhHintGroup = \(groupHintJS);
          const cvhAutoSelectGroup =
            cvhGroups.find((g) => g && cvhHintGroup && g.name === cvhHintGroup) ||
            cvhGroups.find((g) => g && g.type === "select" && g.name !== "GLOBAL" && /proxy|select|node|选择|节点|代理/i.test(g.name || "")) ||
            cvhGroups.find((g) => g && g.type === "select" && g.name !== "GLOBAL");
          const cvhMainGroupName =
            (cvhAutoSelectGroup && cvhAutoSelectGroup.name) ||
            (typeof mainGroup !== "undefined" && mainGroup && mainGroup.name) ||
            (cvhGroups.find((g) => g && g.name && String(g.name).toUpperCase() !== "GLOBAL") || {}).name ||
            (Array.isArray(config.proxies) && config.proxies[0] && config.proxies[0].name) ||
            "DIRECT";
          const cvhDedicatedHint = \(dedicatedHintJS);
          const cvhHasDedicated =
            Boolean(cvhDedicatedHint) &&
            ((Array.isArray(config.proxies) && config.proxies.some((p) => p && p.name === cvhDedicatedHint)) ||
             cvhGroups.some((g) => g && g.name === cvhDedicatedHint));
          const cvhDedicatedProxy = cvhHasDedicated ? cvhDedicatedHint : cvhMainGroupName;
          config["rule-providers"] = Object.assign({}, config["rule-providers"] || {}, {
            "cvh-dedicated": {
              type: "http",
              behavior: "classical",
              format: "yaml",
              url: "http://127.0.0.1:\(port)/rules/dedicated.yaml",
              path: "./rules/cvh-dedicated.yaml",
              proxy: "DIRECT",
              interval: 86400,
            },
            "cvh-direct": {
              type: "http",
              behavior: "classical",
              format: "yaml",
              url: "http://127.0.0.1:\(port)/rules/direct.yaml",
              path: "./rules/cvh-direct.yaml",
              proxy: "DIRECT",
              interval: 86400,
            },
            "cvh-proxy": {
              type: "http",
              behavior: "classical",
              format: "yaml",
              url: "http://127.0.0.1:\(port)/rules/proxy.yaml",
              path: "./rules/cvh-proxy.yaml",
              proxy: "DIRECT",
              interval: 86400,
            },
          });
          const cvhPrependRules = [\(udpRuleLine)
            `RULE-SET,cvh-dedicated,${cvhDedicatedProxy}`,
            "RULE-SET,cvh-direct,DIRECT",
            `RULE-SET,cvh-proxy,${cvhMainGroupName}`,
          ];
          const cvhExistingRules = Array.isArray(config.rules) ? config.rules : [];
          config.rules = [
            ...cvhPrependRules,
            ...cvhExistingRules.filter((r) => !cvhPrependRules.includes(r)),
          ];
          \(endMarker)
        """
    }

    static func injectFencedBlock(
        into scriptContent: String,
        port: UInt16 = LoopbackRuleServer.defaultPort,
        mainGroupHint: String = "",
        dedicatedProxyName: String = "",
        blockDedicatedUDP: Bool = true
    ) throws -> String {
        let cleaned = removeFencedBlock(from: scriptContent)
        guard let regex = try? NSRegularExpression(pattern: "(?m)^([ \\t]*)return\\s+config\\s*;?[ \\t]*$") else {
            throw RerouteError.scriptPatchFailed(L10n.t("Internal regex initialization failed.", "内部正则初始化失败"))
        }
        let ns = cleaned as NSString
        let matches = regex.matches(in: cleaned, range: NSRange(location: 0, length: ns.length))
        guard let lastMatch = matches.last else {
            throw RerouteError.scriptPatchFailed(L10n.t("No `return config;` statement found in enhancement script. Aborted for safety.", "增强脚本中未找到 `return config;` 返回语句，为安全起见已停止修改。"))
        }

        let block = fencedJSBlock(
            port: port,
            mainGroupHint: mainGroupHint,
            dedicatedProxyName: dedicatedProxyName,
            blockDedicatedUDP: blockDedicatedUDP
        ) + "\n\n"
        let mutable = NSMutableString(string: cleaned)
        mutable.insert(block, at: lastMatch.range.location)
        return String(mutable)
    }

    static func removeFencedBlock(from scriptContent: String) -> String {
        guard let startRange = scriptContent.range(of: beginMarker),
              let endRange = scriptContent.range(of: endMarker, range: startRange.upperBound..<scriptContent.endIndex) else {
            return scriptContent
        }

        var cutStart = startRange.lowerBound
        while cutStart > scriptContent.startIndex {
            let prev = scriptContent.index(before: cutStart)
            if scriptContent[prev] == " " || scriptContent[prev] == "\t" {
                cutStart = prev
            } else {
                break
            }
        }

        var cutEnd = endRange.upperBound
        var consumedNewlines = 0
        while cutEnd < scriptContent.endIndex && consumedNewlines < 2 {
            if scriptContent[cutEnd] == "\n" {
                cutEnd = scriptContent.index(after: cutEnd)
                consumedNewlines += 1
            } else if scriptContent[cutEnd] == "\r" {
                cutEnd = scriptContent.index(after: cutEnd)
            } else {
                break
            }
        }

        var result = scriptContent
        result.removeSubrange(cutStart..<cutEnd)
        return result
    }

    static func validateJavaScriptScript(_ scriptContent: String, expectMountedProviders: Bool) -> Result<Void, RerouteError> {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("cvh-check-\(UUID().uuidString).js")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        do {
            try scriptContent.write(to: tempURL, atomically: true, encoding: .utf8)
        } catch {
            return .failure(.scriptValidationFailed(L10n.t("Could not write temporary validation file: \(error.localizedDescription)", "无法写入临时校验文件：\(error.localizedDescription)")))
        }

        if let nodePath = locateNodeBinary() {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: nodePath)
            proc.arguments = ["--check", tempURL.path]
            let errPipe = Pipe()
            proc.standardError = errPipe
            proc.standardOutput = Pipe()
            do {
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus != 0 {
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let errMsg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? L10n.t("Syntax error", "语法错误")
                    return .failure(.scriptValidationFailed(L10n.t("node --check failed: \(errMsg)", "node --check 报错：\(errMsg)")))
                }
            } catch {
                return .failure(.scriptValidationFailed(L10n.t("Failed to run node --check: \(error.localizedDescription)", "执行 node --check 失败：\(error.localizedDescription)")))
            }
        }

        guard let ctx = JSContext() else {
            return .failure(.scriptValidationFailed(L10n.t("Unable to initialize JavaScriptCore validator", "无法初始化 JavaScriptCore 校验环境")))
        }
        var jsException: String? = nil
        ctx.exceptionHandler = { _, exception in
            jsException = exception?.toString() ?? L10n.t("Unknown JS exception", "未知 JS 异常")
        }
        ctx.evaluateScript(scriptContent)
        if let ex = jsException {
            return .failure(.scriptValidationFailed(L10n.t("JS parse exception: \(ex)", "JS 解析异常：\(ex)")))
        }

        let probe = """
        (function() {
          if (typeof main !== "function") return "missing main()";
          const out = main({
            proxies: [{ name: "Node-A" }, { name: "Dedicated-Exit" }],
            "proxy-groups": [{ name: "Proxy", type: "select", proxies: ["Node-A", "Dedicated-Exit"] }],
            rules: ["MATCH,DIRECT"]
          }, "test");
          if (!out || typeof out !== "object") return "main() did not return config object";
          const rp = out["rule-providers"] || {};
          const hasAll = Boolean(rp["cvh-dedicated"] && rp["cvh-direct"] && rp["cvh-proxy"]);
          return hasAll ? "OK_MOUNTED" : "OK_PLAIN";
        })();
        """
        let probeResult = ctx.evaluateScript(probe)?.toString()
        if let ex = jsException {
            return .failure(.scriptValidationFailed(L10n.t("main() dry-run error: \(ex)", "main() 试运行报错：\(ex)")))
        }
        if expectMountedProviders {
            guard probeResult == "OK_MOUNTED" else {
                return .failure(.scriptValidationFailed(L10n.t("Dry-run did not generate complete cvh-* rule providers (result: \(probeResult ?? "nil"))", "试运行未生成完整的 cvh-* 规则集（结果：\(probeResult ?? "nil")）")))
            }
        } else {
            guard probeResult == "OK_PLAIN" || probeResult == "OK_MOUNTED" else {
                return .failure(.scriptValidationFailed(L10n.t("Restored script dry-run failed (result: \(probeResult ?? "nil"))", "还原后的脚本试运行异常（结果：\(probeResult ?? "nil")）")))
            }
        }
        return .success(())
    }

    func mountEnhanceScript(
        scriptPath: String,
        mainGroupHint: String = "",
        dedicatedProxyName: String = "",
        blockDedicatedUDP: Bool = true
    ) -> Result<URL, RerouteError> {
        let targetURL = URL(fileURLWithPath: scriptPath)
        guard let currentContent = try? String(contentsOf: targetURL, encoding: .utf8) else {
            return .failure(.scriptPatchFailed(L10n.t("Unable to read enhancement script: \(scriptPath)", "无法读取增强脚本：\(scriptPath)")))
        }

        do {
            try FileManager.default.createDirectory(at: backupsDirURL, withIntermediateDirectories: true)
            let baseName = targetURL.lastPathComponent
            let originalBackupURL = backupsDirURL.appendingPathComponent("\(baseName).original")
            if !FileManager.default.fileExists(atPath: originalBackupURL.path),
               !Self.containsFencedBlock(currentContent) {
                try currentContent.write(to: originalBackupURL, atomically: true, encoding: .utf8)
            }

            let stamp = Self.backupTimestamp()
            let versionedBackupURL = backupsDirURL.appendingPathComponent("\(baseName).bak-\(stamp)")
            try currentContent.write(to: versionedBackupURL, atomically: true, encoding: .utf8)

            let patched = try Self.injectFencedBlock(
                into: currentContent,
                port: loopbackServer.port,
                mainGroupHint: mainGroupHint,
                dedicatedProxyName: dedicatedProxyName,
                blockDedicatedUDP: blockDedicatedUDP
            )
            if case .failure(let err) = Self.validateJavaScriptScript(patched, expectMountedProviders: true) {
                return .failure(err)
            }
            try patched.write(to: targetURL, atomically: true, encoding: .utf8)
            return .success(versionedBackupURL)
        } catch let err as RerouteError {
            return .failure(err)
        } catch {
            return .failure(.scriptPatchFailed(error.localizedDescription))
        }
    }

    func restoreOriginalScript(scriptPath: String) -> Result<String, RerouteError> {
        let targetURL = URL(fileURLWithPath: scriptPath)
        guard let currentContent = try? String(contentsOf: targetURL, encoding: .utf8) else {
            return .failure(.scriptPatchFailed(L10n.t("Unable to read enhancement script: \(scriptPath)", "无法读取增强脚本：\(scriptPath)")))
        }

        do {
            try FileManager.default.createDirectory(at: backupsDirURL, withIntermediateDirectories: true)
            let baseName = targetURL.lastPathComponent
            let safetyBackupURL = backupsDirURL.appendingPathComponent("\(baseName).bak-pre-restore-\(Self.backupTimestamp())")
            try currentContent.write(to: safetyBackupURL, atomically: true, encoding: .utf8)

            let originalBackupURL = backupsDirURL.appendingPathComponent("\(baseName).original")
            let restoredContent: String
            let sourceNote: String
            if FileManager.default.fileExists(atPath: originalBackupURL.path),
               let orig = try? String(contentsOf: originalBackupURL, encoding: .utf8) {
                restoredContent = orig
                sourceNote = L10n.t("Restored \(baseName) from original backup", "已从永久原始备份还原 \(baseName)")
            } else {
                restoredContent = Self.removeFencedBlock(from: currentContent)
                sourceNote = L10n.t("Removed ClashVergeHUD injected block", "已清除 ClashVergeHUD 注入区块")
            }

            if case .failure(let err) = Self.validateJavaScriptScript(restoredContent, expectMountedProviders: false) {
                return .failure(err)
            }
            try restoredContent.write(to: targetURL, atomically: true, encoding: .utf8)
            return .success(sourceNote)
        } catch let err as RerouteError {
            return .failure(err)
        } catch {
            return .failure(.scriptPatchFailed(error.localizedDescription))
        }
    }

    // MARK: - Live Reroute / Delete / Undo With Verification & Rollback

    func applyReroute(
        override candidate: RuleOverride,
        matchingConnectionIDs: [String],
        laneLabel: String? = nil,
        blockDedicatedUDP: Bool = true
    ) -> Result<RerouteCommitSummary, RerouteError> {
        applyReroutes(
            overrides: [candidate],
            matchingConnectionIDs: matchingConnectionIDs,
            laneLabel: laneLabel,
            blockDedicatedUDP: blockDedicatedUDP
        )
    }

    func applyReroutes(
        overrides candidates: [RuleOverride],
        matchingConnectionIDs: [String],
        laneLabel: String? = nil,
        blockDedicatedUDP: Bool = true,
        customDescription: String? = nil
    ) -> Result<RerouteCommitSummary, RerouteError> {
        var uniqueCandidates: [RuleOverride] = []
        var seenIDs = Set<String>()
        for candidate in candidates where seenIDs.insert(candidate.id).inserted {
            uniqueCandidates.append(candidate)
        }
        guard let first = uniqueCandidates.first else {
            return .failure(.missingTargetIdentity(L10n.t("No rules provided to apply.", "未提供需要写入的规则。")))
        }

        let current = self.overrides
        let (next, affectedLanes) = Self.upsertBatch(uniqueCandidates, into: current)
        let udpHint = (first.lane == .dedicated && blockDedicatedUDP) ? L10n.t(" (UDP blocked)", "（同步禁 UDP）") : ""
        let targetName = laneLabel ?? first.lane.title
        let desc: String
        if let customDescription, !customDescription.isEmpty {
            desc = customDescription
        } else if uniqueCandidates.count == 1 {
            desc = L10n.t("Routed \(first.displayLabel) → \(targetName)\(udpHint)", "将「\(first.displayLabel)」切至\(targetName)\(udpHint)")
        } else {
            desc = L10n.t(
                "Routed \(uniqueCandidates.count) targets (\(first.displayLabel)…) → \(targetName)\(udpHint)",
                "批量将 \(uniqueCandidates.count) 项（\(first.displayLabel) 等）切至\(targetName)\(udpHint)"
            )
        }

        return commitMutation(
            previousRules: current,
            nextRules: next,
            affectedLanes: affectedLanes,
            targetOverrides: uniqueCandidates,
            undoDescription: desc,
            recordUndo: true,
            matchingConnectionIDs: matchingConnectionIDs,
            skipAlreadyRoutedByTargetRule: true
        )
    }

    func deleteOverride(
        id: String,
        matchingConnectionIDs: [String],
        laneLabel: String? = nil
    ) -> Result<RerouteCommitSummary, RerouteError> {
        let current = self.overrides
        let (next, removed) = Self.remove(id: id, from: current)
        guard let removed else {
            return .failure(.missingTargetIdentity(L10n.t("Rule record to delete was not found.", "未找到要删除的规则记录。")))
        }
        let targetName = laneLabel ?? removed.lane.shortLabel
        let desc = L10n.t("Removed \(targetName) rule for \(removed.displayLabel)", "删除「\(removed.displayLabel)」的\(targetName)规则")
        return commitMutation(
            previousRules: current,
            nextRules: next,
            affectedLanes: [removed.lane],
            targetOverrides: [removed],
            undoDescription: desc,
            recordUndo: true,
            matchingConnectionIDs: matchingConnectionIDs
        )
    }

    func undoLastAction(
        connectionIDsResolver: ([RuleOverride]) -> [String]
    ) -> Result<RerouteCommitSummary, RerouteError> {
        lock.lock()
        guard let snapshot = _undoStack.last else {
            lock.unlock()
            return .failure(.nothingToUndo)
        }
        let current = _overrides
        lock.unlock()

        let affectedLanes = Self.diffAffectedLanes(from: current, to: snapshot.previousRules)
            .union(snapshot.affectedLanes)
        let connIDs = connectionIDsResolver(snapshot.targetOverrides)

        let result = commitMutation(
            previousRules: current,
            nextRules: snapshot.previousRules,
            affectedLanes: affectedLanes,
            targetOverrides: snapshot.targetOverrides,
            undoDescription: L10n.t("Undone: \(snapshot.description)", "已撤销：\(snapshot.description)"),
            recordUndo: false,
            matchingConnectionIDs: connIDs
        )

        if case .success = result {
            lock.lock()
            if !_undoStack.isEmpty { _undoStack.removeLast() }
            lock.unlock()
        }
        return result
    }

    private func commitMutation(
        previousRules: [RuleOverride],
        nextRules: [RuleOverride],
        affectedLanes: Set<RouteLane>,
        targetOverrides: [RuleOverride],
        undoDescription: String,
        recordUndo: Bool,
        matchingConnectionIDs: [String],
        skipAlreadyRoutedByTargetRule: Bool = false
    ) -> Result<RerouteCommitSummary, RerouteError> {
        let startTime = DispatchTime.now()

        if !loopbackServer.isListening {
            loopbackServer.start()
        }

        // Step 1: Persist to disk atomically and update loopback server memory cache
        do {
            try saveToDisk(nextRules)
        } catch {
            return .failure(.persistFailed(error.localizedDescription))
        }
        syncPayloadsToLoopbackServer(for: nextRules)

        // Step 2: Hot-reload every affected rule provider in Mihomo (auto-sync provider names on 404 once)
        let sortedLanes = affectedLanes.sorted { $0.rawValue < $1.rawValue }
        var didSyncProviders = false
        for lane in sortedLanes {
            var provider = activeProviderName(for: lane)
            if case .failure(let err) = mihomoAPI.reloadRuleProvider(name: provider) {
                if case .httpStatus(404, _) = err, !didSyncProviders {
                    didSyncProviders = true
                    if checkMountStatus(scriptPath: nil) == .ready {
                        provider = activeProviderName(for: lane)
                        if case .success = mihomoAPI.reloadRuleProvider(name: provider) {
                            continue
                        }
                    }
                }
                rollback(to: previousRules, lanesToResync: sortedLanes)
                if case .httpStatus(404, _) = err {
                    return .failure(.providersNotReady)
                }
                return .failure(.reloadFailed(err.localizedDescription))
            }
        }

        // Step 3: Double-check via GET /providers/rules that ruleCount matches expected count
        switch mihomoAPI.fetchRuleProviders() {
        case .failure(let err):
            rollback(to: previousRules, lanesToResync: sortedLanes)
            return .failure(.reloadFailed(L10n.t("Verification read failed: \(err.localizedDescription)", "二次核验读取失败：\(err.localizedDescription)")))
        case .success(let providers):
            for lane in sortedLanes {
                let provider = activeProviderName(for: lane)
                let expected = nextRules.filter { $0.lane == lane }.count
                let actual = providers[provider]?.ruleCount
                guard actual == expected else {
                    rollback(to: previousRules, lanesToResync: sortedLanes)
                    return .failure(.verifyCountMismatch(provider: provider, expected: expected, actual: actual))
                }
            }
        }

        // Step 4: Commit in-memory state + undo history
        lock.lock()
        _overrides = nextRules
        if recordUndo {
            _undoStack.append(UndoSnapshot(
                previousRules: previousRules,
                affectedLanes: affectedLanes,
                targetOverrides: targetOverrides,
                description: undoDescription
            ))
            if _undoStack.count > maxUndoDepth {
                _undoStack.removeFirst(_undoStack.count - maxUndoDepth)
            }
        }
        lock.unlock()

        // Step 5: Surgically close old active connections AND re-query live connections after
        // provider reload to eliminate the race window for sockets opened mid-reload.
        var idsToClose = Set(matchingConnectionIDs)
        if let liveConnections = mihomoAPI.fetchActiveConnections() {
            for conn in liveConnections where !ConnectionClassifier.isInnerRelay(conn) {
                let meta = conn.metadata
                let host = [meta.host, meta.sniffHost, meta.destinationIP]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first(where: { !$0.isEmpty }) ?? ""
                let rawProcess = meta.process ?? ""
                let processPath = meta.processPath ?? ""

                for rule in targetOverrides {
                    guard rule.matches(host: host, rawProcess: rawProcess, processPath: processPath) else {
                        continue
                    }
                    if skipAlreadyRoutedByTargetRule,
                       conn.rule == "RuleSet",
                       conn.rulePayload == activeProviderName(for: rule.lane) {
                        continue
                    }
                    idsToClose.insert(conn.id)
                    break
                }
            }
        }

        var closedCount = 0
        for connID in idsToClose {
            if case .success = mihomoAPI.closeConnection(id: connID) {
                closedCount += 1
            }
        }

        let elapsedNs = DispatchTime.now().uptimeNanoseconds - startTime.uptimeNanoseconds
        let elapsedMs = max(1, Int(elapsedNs / 1_000_000))
        return .success(RerouteCommitSummary(
            description: undoDescription,
            elapsedMs: elapsedMs,
            closedConnections: closedCount
        ))
    }

    private func rollback(to previousRules: [RuleOverride], lanesToResync: [RouteLane]) {
        try? saveToDisk(previousRules)
        syncPayloadsToLoopbackServer(for: previousRules)
        for lane in lanesToResync {
            _ = mihomoAPI.reloadRuleProvider(name: activeProviderName(for: lane))
        }
    }

    // MARK: - Persistence & Helpers

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: rulesFileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([RuleOverride].self, from: data) {
            lock.lock()
            _overrides = decoded
            lock.unlock()
        }
    }

    private func saveToDisk(_ list: [RuleOverride]) throws {
        try FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(list)
        try data.write(to: rulesFileURL, options: .atomic)
    }

    private func syncPayloadsToLoopbackServer(for list: [RuleOverride]) {
        var map: [RouteLane: String] = [:]
        for lane in RouteLane.allCases {
            map[lane] = Self.renderYAML(for: list, lane: lane)
        }
        loopbackServer.updatePayloads(map)
    }

    private static func isIPAddress(_ host: String) -> Bool {
        let stripped = host.split(separator: "/", maxSplits: 1).first.map(String.init) ?? host
        var ipv4 = in_addr()
        if inet_pton(AF_INET, stripped, &ipv4) == 1 { return true }
        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, stripped, &ipv6) == 1 { return true }
        return false
    }

    private static func extractAppBundlePath(from path: String) -> String? {
        guard !path.isEmpty else { return nil }
        if let range = path.range(of: ".app/", options: .caseInsensitive) {
            let endIdx = path.index(range.lowerBound, offsetBy: 4)
            return String(path[..<endIdx])
        }
        if path.lowercased().hasSuffix(".app") {
            return path
        }
        return nil
    }

    /// Escapes Go RE2 regex metacharacters without escaping `/` (Go RE2 rejects `\/`).
    private static func escapeRegex(_ literal: String) -> String {
        let special: Set<Character> = ["\\", ".", "+", "*", "?", "(", ")", "|", "[", "]", "{", "}", "^", "$"]
        var out = ""
        out.reserveCapacity(literal.count + 4)
        for ch in literal {
            if special.contains(ch) {
                out.append("\\")
            }
            out.append(ch)
        }
        return out
    }

    private static func locateNodeBinary() -> String? {
        let home = NSHomeDirectory()
        let candidates = [
            "\(home)/.local/bin/node",
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            "/usr/bin/node"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private static func backupTimestamp() -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd-HHmmss"
        return df.string(from: Date())
    }
}
