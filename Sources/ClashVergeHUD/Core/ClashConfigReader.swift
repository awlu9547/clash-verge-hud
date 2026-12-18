import Foundation

// MARK: - Shared Domain Models

enum RouteLane: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case dedicated = "dedicated"
    case proxy = "proxy"
    case direct = "direct"

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "dedicated", "static":
            self = .dedicated
        case "direct":
            self = .direct
        case "proxy":
            self = .proxy
        default:
            // Gracefully migrate any legacy custom main-proxy lane identifier to `.proxy`.
            self = .proxy
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    var title: String {
        switch self {
        case .dedicated: return L10n.t("Dedicated", "专属出口")
        case .proxy: return L10n.t("Proxy", "主代理")
        case .direct: return L10n.t("Direct", "直连")
        }
    }

    var shortLabel: String {
        switch self {
        case .dedicated: return L10n.t("Dedicated", "专属")
        case .proxy: return L10n.t("Proxy", "代理")
        case .direct: return L10n.t("Direct", "直连")
        }
    }

    var providerName: String {
        switch self {
        case .dedicated: return "cvh-dedicated"
        case .proxy: return "cvh-proxy"
        case .direct: return "cvh-direct"
        }
    }

    var endpointFileName: String {
        switch self {
        case .dedicated: return "dedicated.yaml"
        case .proxy: return "proxy.yaml"
        case .direct: return "direct.yaml"
        }
    }
}

struct QuotaInfo: Sendable, Equatable {
    var profileName: String = "Proxy"
    var activeNode: String = "…"
    var uploadBytes: Int64 = 0
    var downloadBytes: Int64 = 0
    var totalBytes: Int64 = 0
    var expireDate: Date? = nil
    var lastSyncDate: Date? = nil
    /// Kept strictly in memory for HEAD quota checks; never logged, persisted, or displayed.
    var subscriptionURL: String? = nil
    var syncSourceLabel: String = "Clash cache"

    var usedBytes: Int64 { uploadBytes + downloadBytes }
    var remainingBytes: Int64 { max(0, totalBytes - usedBytes) }
    var remainingRatio: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(remainingBytes) / Double(totalBytes)
    }
    var remainingGB: Double { Double(remainingBytes) / 1_073_741_824.0 }
    var totalGB: Double { Double(totalBytes) / 1_073_741_824.0 }
}

struct UnifiedRuleItem: Identifiable, Sendable {
    let id: String
    let pattern: String
    let lane: RouteLane
    let source: String
    let overrideID: String?

    init(id: String, pattern: String, lane: RouteLane, source: String, overrideID: String? = nil) {
        self.id = id
        self.pattern = pattern
        self.lane = lane
        self.source = source
        self.overrideID = overrideID
    }
}

struct DedicatedListenerInfo: Sendable, Equatable {
    let name: String
    let port: Int
    let proxy: String
}

struct BypassSummary: Sendable, Equatable {
    var systemBypassDomains: [String] = []
    var tunExcludedCIDRs: [String] = []
    var tunExcludedRawCIDRs: [String] = []
    var fakeIPFilters: [String] = []
    var dedicatedListeners: [DedicatedListenerInfo] = []
}

struct ClashConfigSnapshot: Sendable {
    var quota: QuotaInfo
    var customProxyNames: [String]
    var dedicatedProxyNames: Set<String>
    var dedicatedListenerNames: Set<String>
    var unifiedRules: [UnifiedRuleItem]
    var bypassSummary: BypassSummary
    var activeScriptPath: String?
    var activeScriptIsGlobalFallback: Bool
    var mainSelectorGroupName: String
}

struct SubscriptionUserInfo: Sendable, Equatable {
    let uploadBytes: Int64?
    let downloadBytes: Int64?
    let totalBytes: Int64
    let expireDate: Date?
}

// MARK: - Read-Only Clash Verge Config Reader

final class ClashConfigReader: Sendable {
    let clashBaseDir: String

    init(clashBaseDir: String = ClashConfigReader.defaultBaseDir()) {
        self.clashBaseDir = clashBaseDir
    }

    static func defaultBaseDir() -> String {
        NSHomeDirectory() + "/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev"
    }

    static func isPreferredSelectorGroupName(_ name: String) -> Bool {
        let lower = name.lowercased()
        let ignored = ["global", "direct", "reject", "adblock", "广告", "拦截", "国内", "domestic", "fallback", "final", "漏网之鱼"]
        if ignored.contains(where: { lower.contains($0) }) {
            return false
        }
        let preferred = ["proxy", "select", "node", "选择", "节点", "代理", "手动", "manual"]
        return preferred.contains(where: { lower.contains($0) })
    }

    func loadSnapshot(
        preserving existingQuota: QuotaInfo = QuotaInfo(),
        configuredDedicatedProxies: Set<String> = []
    ) -> ClashConfigSnapshot {
        let profilesPath = clashBaseDir + "/profiles.yaml"
        let vergePath = clashBaseDir + "/verge.yaml"

        var quota = existingQuota
        var customProxyNames: [String] = []
        let dedicatedProxyNames = configuredDedicatedProxies
        var dedicatedListenerNames = Set<String>()
        var mainSelectorGroupName = ""
        var firstNonUtilitySelectedGroup = ""
        var firstNonUtilitySelectedNow = ""

        var rulesFile: String? = nil
        var scriptFile: String? = nil
        var mergeFile: String? = nil
        var proxiesFile: String? = nil

        if let text = try? String(contentsOfFile: profilesPath, encoding: .utf8) {
            let lines = text.components(separatedBy: .newlines)
            var currentUID = ""
            for l in lines {
                let t = l.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("current:") {
                    currentUID = cleanYAMLVal(t.dropFirst("current:".count))
                    break
                }
            }

            var inTarget = false
            var inExtra = false
            var inOption = false
            var inSelected = false
            var selectedGroupName = ""

            for raw in lines {
                let t = raw.trimmingCharacters(in: .whitespaces)
                if raw.hasPrefix("- uid:") {
                    let uid = cleanYAMLVal(t.dropFirst("- uid:".count))
                    inTarget = (uid == currentUID)
                    inExtra = false
                    inOption = false
                    inSelected = false
                    continue
                }
                guard inTarget else { continue }

                if raw.hasPrefix("  ") && !raw.hasPrefix("    ") {
                    inExtra = (t == "extra:")
                    inOption = (t == "option:")
                    inSelected = (t == "selected:")
                    if t.hasPrefix("name:") {
                        let v = cleanYAMLVal(t.dropFirst(5))
                        if !v.isEmpty { quota.profileName = v }
                    } else if t.hasPrefix("url:") {
                        quota.subscriptionURL = cleanYAMLVal(t.dropFirst(4))
                    } else if t.hasPrefix("updated:"), let ts = TimeInterval(cleanYAMLVal(t.dropFirst(8))) {
                        if quota.syncSourceLabel == "Clash cache" || quota.lastSyncDate == nil {
                            quota.lastSyncDate = Date(timeIntervalSince1970: ts)
                        }
                    }
                    continue
                }

                if inExtra {
                    if t.hasPrefix("upload:"), let v = Int64(cleanYAMLVal(t.dropFirst(7))) { quota.uploadBytes = v }
                    else if t.hasPrefix("download:"), let v = Int64(cleanYAMLVal(t.dropFirst(9))) { quota.downloadBytes = v }
                    else if t.hasPrefix("total:"), let v = Int64(cleanYAMLVal(t.dropFirst(6))) { quota.totalBytes = v }
                    else if t.hasPrefix("expire:"), let ts = TimeInterval(cleanYAMLVal(t.dropFirst(7))) {
                        quota.expireDate = Date(timeIntervalSince1970: ts)
                    }
                } else if inSelected {
                    if t.hasPrefix("- name:") {
                        selectedGroupName = cleanYAMLVal(t.dropFirst(7))
                        if mainSelectorGroupName.isEmpty && Self.isPreferredSelectorGroupName(selectedGroupName) {
                            mainSelectorGroupName = selectedGroupName
                        } else if firstNonUtilitySelectedGroup.isEmpty && !selectedGroupName.isEmpty && selectedGroupName.uppercased() != "GLOBAL" {
                            firstNonUtilitySelectedGroup = selectedGroupName
                        }
                    } else if t.hasPrefix("now:") {
                        let v = cleanYAMLVal(t.dropFirst(4))
                        if !v.isEmpty {
                            if selectedGroupName == mainSelectorGroupName && (quota.activeNode == "…" || quota.activeNode.isEmpty) {
                                quota.activeNode = v
                            } else if selectedGroupName == firstNonUtilitySelectedGroup && firstNonUtilitySelectedNow.isEmpty {
                                firstNonUtilitySelectedNow = v
                            }
                        }
                    }
                } else if inOption {
                    if t.hasPrefix("rules:") { rulesFile = appendExtensionIfNeeded(cleanYAMLVal(t.dropFirst(6)), ext: ".yaml") }
                    else if t.hasPrefix("script:") { scriptFile = appendExtensionIfNeeded(cleanYAMLVal(t.dropFirst(7)), ext: ".js") }
                    else if t.hasPrefix("merge:") { mergeFile = appendExtensionIfNeeded(cleanYAMLVal(t.dropFirst(6)), ext: ".yaml") }
                    else if t.hasPrefix("proxies:") { proxiesFile = appendExtensionIfNeeded(cleanYAMLVal(t.dropFirst(8)), ext: ".yaml") }
                }
            }
        }

        if mainSelectorGroupName.isEmpty {
            mainSelectorGroupName = firstNonUtilitySelectedGroup
            if (quota.activeNode == "…" || quota.activeNode.isEmpty) && !firstNonUtilitySelectedNow.isEmpty {
                quota.activeNode = firstNonUtilitySelectedNow
            }
        }

        if let pf = proxiesFile,
           let ptxt = try? String(contentsOfFile: clashBaseDir + "/profiles/" + pf, encoding: .utf8) {
            var seen = Set<String>()
            for line in ptxt.components(separatedBy: .newlines) {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("- name:") {
                    let n = cleanYAMLVal(t.dropFirst(7))
                    if !n.isEmpty && seen.insert(n).inserted {
                        customProxyNames.append(n)
                    }
                }
            }
        }

        var collectedRules: [UnifiedRuleItem] = []
        var bypass = BypassSummary()

        // 1) Dedicated listeners from merge file
        if let mf = mergeFile,
           let mtxt = try? String(contentsOfFile: clashBaseDir + "/profiles/" + mf, encoding: .utf8) {
            var curName = ""
            var curPort = 0
            var curProxy = ""
            for line in mtxt.components(separatedBy: .newlines) {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("- name:") { curName = cleanYAMLVal(t.dropFirst(7)) }
                else if t.hasPrefix("port:"), let p = Int(cleanYAMLVal(t.dropFirst(5))) { curPort = p }
                else if t.hasPrefix("proxy:") {
                    curProxy = cleanYAMLVal(t.dropFirst(6))
                    if !curName.isEmpty && curPort > 0 {
                        bypass.dedicatedListeners.append(DedicatedListenerInfo(name: curName, port: curPort, proxy: curProxy))
                        let isDedicated = dedicatedProxyNames.contains(curProxy)
                        if isDedicated {
                            dedicatedListenerNames.insert(curName)
                        }
                        collectedRules.append(UnifiedRuleItem(
                            id: "listener-\(curPort)",
                            pattern: "127.0.0.1:\(curPort) (\(curName))",
                            lane: isDedicated ? .dedicated : .proxy,
                            source: L10n.t("Local Listener → \(curProxy)", "本地监听端口 → \(curProxy)")
                        ))
                    }
                }
            }
        }

        // 2) Custom prepend rules
        if let rf = rulesFile,
           let rtxt = try? String(contentsOfFile: clashBaseDir + "/profiles/" + rf, encoding: .utf8) {
            var idx = 0
            for line in rtxt.components(separatedBy: .newlines) {
                let t = line.trimmingCharacters(in: .whitespaces)
                guard t.hasPrefix("- ") else { continue }
                let ruleBody = String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if ruleBody.hasSuffix(",REJECT") { continue }
                let parts = ruleBody.split(separator: ",").map(String.init)
                guard parts.count >= 3 else { continue }
                let type = parts[0]
                let payload = parts[1]
                let target = parts[2]
                let lane: RouteLane
                if dedicatedProxyNames.contains(target) {
                    lane = .dedicated
                } else if target.uppercased() == "DIRECT" {
                    lane = .direct
                } else {
                    lane = .proxy
                }
                idx += 1
                let prettyPayload = payload
                    .replacingOccurrences(of: "^", with: "")
                    .replacingOccurrences(of: "[.]", with: ".")
                    .replacingOccurrences(of: ".*", with: "*")
                let sourceText = L10n.t("Clash Custom Rule · \(type)", "Clash 自定义规则 · \(type)")
                collectedRules.append(UnifiedRuleItem(
                    id: "rule-\(idx)",
                    pattern: prettyPayload,
                    lane: lane,
                    source: sourceText
                ))
            }
        }

        // 3) Resolve active enhance script (prefer per-profile script; fallback to Clash Verge Rev global Script.js)
        var activeScriptPath: String? = nil
        var activeScriptIsGlobalFallback = false
        if let sf = scriptFile {
            let candidate = clashBaseDir + "/profiles/" + sf
            if FileManager.default.fileExists(atPath: candidate) {
                activeScriptPath = candidate
            }
        }
        if activeScriptPath == nil {
            let globalScript = clashBaseDir + "/profiles/Script.js"
            if FileManager.default.fileExists(atPath: globalScript) {
                activeScriptPath = globalScript
                activeScriptIsGlobalFallback = true
            }
        }

        // Parse TUN route-exclude & fake-ip-filter from enhance script (privacy-safe summaries)
        if let sp = activeScriptPath,
           let stxt = try? String(contentsOfFile: sp, encoding: .utf8) {
            var customHostIPCount = 0
            if let cidrRegex = try? NSRegularExpression(pattern: "\"([0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}/[0-9]{1,2})\"") {
                let ns = stxt as NSString
                let matches = cidrRegex.matches(in: stxt, range: NSRange(location: 0, length: ns.length))
                for m in matches {
                    let cidr = ns.substring(with: m.range(at: 1))
                    if !bypass.tunExcludedRawCIDRs.contains(cidr) {
                        bypass.tunExcludedRawCIDRs.append(cidr)
                    }
                    if cidr.hasPrefix("192.168.") || cidr.hasPrefix("10.") || cidr.hasPrefix("172.16.") {
                        if !bypass.tunExcludedCIDRs.contains("RFC1918 LAN") {
                            bypass.tunExcludedCIDRs.append("RFC1918 LAN")
                        }
                    } else if cidr.hasSuffix("/32") {
                        customHostIPCount += 1
                    } else if !bypass.tunExcludedCIDRs.contains(cidr) {
                        bypass.tunExcludedCIDRs.append(cidr)
                    }
                }
            }
            if customHostIPCount > 0 {
                bypass.tunExcludedCIDRs.append(L10n.t("Custom /32 Direct IPs (\(customHostIPCount))", "自定义 /32 直连 IP (\(customHostIPCount))"))
            }
            if let domRegex = try? NSRegularExpression(pattern: "\"([*+a-zA-Z0-9._-]+\\.(?:com|cn|local|lan|net|org))\"") {
                let ns = stxt as NSString
                let matches = domRegex.matches(in: stxt, range: NSRange(location: 0, length: ns.length))
                for m in matches {
                    let d = ns.substring(with: m.range(at: 1))
                    if !bypass.fakeIPFilters.contains(d) { bypass.fakeIPFilters.append(d) }
                }
            }
        }

        // 4) system_proxy_bypass from verge.yaml
        if let vtxt = try? String(contentsOfFile: vergePath, encoding: .utf8) {
            for line in vtxt.components(separatedBy: .newlines) {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("system_proxy_bypass:") {
                    let raw = cleanYAMLVal(t.dropFirst("system_proxy_bypass:".count))
                    bypass.systemBypassDomains = raw
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    break
                }
            }
        }

        if !bypass.tunExcludedCIDRs.isEmpty {
            collectedRules.append(UnifiedRuleItem(
                id: "bypass-tun",
                pattern: bypass.tunExcludedCIDRs.joined(separator: ", "),
                lane: .direct,
                source: "TUN route-exclude-address"
            ))
        }
        if !bypass.systemBypassDomains.isEmpty {
            collectedRules.append(UnifiedRuleItem(
                id: "bypass-sys",
                pattern: bypass.systemBypassDomains.prefix(5).joined(separator: ", ")
                    + (bypass.systemBypassDomains.count > 5 ? " (+\(bypass.systemBypassDomains.count - 5))" : ""),
                lane: .direct,
                source: "system_proxy_bypass (verge.yaml)"
            ))
        }

        return ClashConfigSnapshot(
            quota: quota,
            customProxyNames: customProxyNames,
            dedicatedProxyNames: dedicatedProxyNames,
            dedicatedListenerNames: dedicatedListenerNames,
            unifiedRules: collectedRules,
            bypassSummary: bypass,
            activeScriptPath: activeScriptPath,
            activeScriptIsGlobalFallback: activeScriptIsGlobalFallback,
            mainSelectorGroupName: mainSelectorGroupName
        )
    }

    static func parseSubscriptionUserInfo(_ header: String) -> SubscriptionUserInfo? {
        var vals: [String: Int64] = [:]
        for part in header.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            if kv.count == 2 {
                let k = kv[0].trimmingCharacters(in: .whitespaces).lowercased()
                let v = kv[1].trimmingCharacters(in: .whitespaces)
                if let num = Int64(v) {
                    vals[k] = num
                } else if let dbl = Double(v) {
                    vals[k] = Int64(dbl)
                }
            }
        }
        guard let total = vals["total"], total > 0 else { return nil }
        let expireDate: Date? = vals["expire"].flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
        return SubscriptionUserInfo(
            uploadBytes: vals["upload"],
            downloadBytes: vals["download"],
            totalBytes: total,
            expireDate: expireDate
        )
    }

    static func fetchSubscriptionUserInfo(
        urlString: String,
        completion: @escaping @Sendable (SubscriptionUserInfo?) -> Void
    ) {
        guard let url = URL(string: urlString) else {
            completion(nil)
            return
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.httpMethod = "HEAD"
        req.setValue("clash-verge/v2", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { _, response, _ in
            let header = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "subscription-userinfo")
            completion(header.flatMap { parseSubscriptionUserInfo($0) })
        }.resume()
    }

    /// Checks whether an IPv4 address falls inside any CIDR in `cidrs` (used for honest TUN-bypass hints).
    static func isIPv4(_ ip: String, containedInAnyCIDR cidrs: [String]) -> Bool {
        guard let ipVal = parseIPv4(ip) else { return false }
        for cidr in cidrs {
            let parts = cidr.split(separator: "/")
            guard parts.count == 2,
                  let netVal = parseIPv4(String(parts[0])),
                  let prefix = Int(parts[1]),
                  (0...32).contains(prefix) else { continue }
            let mask: UInt32 = prefix == 0 ? 0 : (UInt32.max << (32 - prefix))
            if (ipVal & mask) == (netVal & mask) {
                return true
            }
        }
        return false
    }

    private static func parseIPv4(_ s: String) -> UInt32? {
        let octets = s.split(separator: ".")
        guard octets.count == 4 else { return nil }
        var result: UInt32 = 0
        for part in octets {
            guard let byte = UInt32(part), byte <= 255 else { return nil }
            result = (result << 8) | byte
        }
        return result
    }

    private func appendExtensionIfNeeded(_ name: String, ext: String) -> String {
        guard !name.isEmpty else { return name }
        return name.hasSuffix(ext) ? name : name + ext
    }

    private func cleanYAMLVal(_ sub: Substring) -> String {
        var s = String(sub).trimmingCharacters(in: .whitespacesAndNewlines)
        if (s.hasPrefix("'") && s.hasSuffix("'")) || (s.hasPrefix("\"") && s.hasSuffix("\"")) {
            s = String(s.dropFirst().dropLast())
        }
        return s
    }
}
