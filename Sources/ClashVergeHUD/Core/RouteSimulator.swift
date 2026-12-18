import Foundation
import Darwin

// MARK: - Unconnected Domain / IP Route Simulator

struct RouteSimulationResult: Equatable, Sendable {
    let queriedHost: String
    let predictedLane: RouteLane?     // nil when rejected (e.g. adblock REJECT)
    let isRejected: Bool
    let exitDisplay: String
    let proxyChain: [String]
    let matchedRuleText: String
    let ruleSourceLabel: String
    let notes: [String]
    let existingOverride: RuleOverride?
    var canPresetRule: Bool = true
    var cannotPresetReason: String? = nil
}

enum RouteSimulator {
    /// Extracts and validates a domain name or IPv4/IPv6 literal from user search input.
    /// Returns `nil` for plain app-name queries (e.g. "Chrome", "Safari") or incomplete fragments (e.g. "api.").
    static func extractQueryableHost(from rawInput: String) -> String? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }

        var working = trimmed
        if let schemeRange = working.range(of: "://") {
            let prefix = working[..<schemeRange.lowerBound]
            if !prefix.isEmpty && prefix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == ".") }) {
                working = String(working[schemeRange.upperBound...])
            }
        }
        if let cutIdx = working.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            working = String(working[..<cutIdx])
        }
        if let atIdx = working.lastIndex(of: "@") {
            working = String(working[working.index(after: atIdx)...])
        }

        if working.hasPrefix("["), let closeIdx = working.firstIndex(of: "]") {
            working = String(working[working.index(after: working.startIndex)..<closeIdx])
        } else {
            let colons = working.filter { $0 == ":" }.count
            if colons == 1, let colonIdx = working.firstIndex(of: ":") {
                let portPart = working[working.index(after: colonIdx)...]
                if !portPart.isEmpty && portPart.allSatisfy(\.isNumber) {
                    working = String(working[..<colonIdx])
                }
            }
        }

        while working.hasSuffix(".") {
            working.removeLast()
        }
        let host = working.lowercased()
        guard !host.isEmpty else { return nil }

        if host == "localhost" || isIPv4Address(host) || isIPv6Address(host) {
            return host
        }

        // Validate domain syntax: at least two labels, no empty label, valid TLD >= 2 chars
        guard host.contains("."), !host.contains("..") else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return nil }
        for label in labels {
            guard !label.isEmpty,
                  !label.hasPrefix("-"),
                  !label.hasSuffix("-"),
                  label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
                return nil
            }
        }
        guard let tld = labels.last,
              tld.count >= 2,
              tld.contains(where: \.isLetter) else {
            return nil
        }
        return host
    }

    static func isLoopbackHost(_ rawHost: String) -> Bool {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host == "localhost" || host == "::1" { return true }
        return isIPv4Address(host) && ClashConfigReader.isIPv4(host, containedInAnyCIDR: ["127.0.0.0/8"])
    }

    static func simulate(
        rawQuery: String,
        managedOverrides: [RuleOverride],
        mountStatus: RuleMountStatus,
        mihomoRules: [MihomoRuleEntry],
        proxies: [String: MihomoProxyEntry] = [:],
        dedicatedProxyNames: Set<String> = [],
        primaryDedicatedProxy: String? = nil,
        blockDedicatedUDP: Bool = true,
        bypassSummary: BypassSummary = BypassSummary(),
        activeNode: String = "",
        mainSelectorGroupName: String = "Proxy"
    ) -> RouteSimulationResult? {
        guard let host = extractQueryableHost(from: rawQuery) else { return nil }

        let resolvedMainGroup = mainSelectorGroupName.isEmpty ? "Proxy" : mainSelectorGroupName
        let isIPv4 = isIPv4Address(host)
        let isIPv6 = isIPv6Address(host)
        var notes: [String] = []

        if matchesSystemBypass(host: host, patterns: bypassSummary.systemBypassDomains) {
            notes.append(L10n.t("Matched system_proxy_bypass (verge.yaml)", "已在系统代理绕过白名单（verge.yaml）"))
        }

        let exactOverride = managedOverrides.first { rule in
            overrideMatchesHost(rule, host: host, isIPv4: isIPv4)
        }

        // 1) Localhost / Loopback always stays local direct
        if isLoopbackHost(host) {
            return RouteSimulationResult(
                queriedHost: host,
                predictedLane: .direct,
                isRejected: false,
                exitDisplay: "DIRECT",
                proxyChain: ["DIRECT"],
                matchedRuleText: L10n.t("Loopback Address", "本机回环地址 (Loopback)"),
                ruleSourceLabel: L10n.t("Kernel Loopback Direct", "系统内核回环直连"),
                notes: notes,
                existingOverride: exactOverride,
                canPresetRule: false,
                cannotPresetReason: L10n.t("Loopback addresses always bypass Clash rules.", "本机回环地址始终直连，绕开 Clash 规则引擎，无需预设分流。")
            )
        }

        // 2) Kernel-level TUN route-exclude-address (bypasses Mihomo completely)
        if isIPv4, let matchedCIDR = firstMatchingCIDR(ip: host, cidrs: bypassSummary.tunExcludedRawCIDRs) {
            return RouteSimulationResult(
                queriedHost: host,
                predictedLane: .direct,
                isRejected: false,
                exitDisplay: "DIRECT",
                proxyChain: ["DIRECT"],
                matchedRuleText: "TUN route-exclude (\(matchedCIDR))",
                ruleSourceLabel: L10n.t("TUN Route Exclude (Bypasses Clash)", "TUN 底层路由排除（彻底绕开 Clash）"),
                notes: notes,
                existingOverride: exactOverride,
                canPresetRule: false,
                cannotPresetReason: L10n.t("Excluded from TUN routing; bypasses Clash rules.", "该地址在 TUN 路由排除名单内，绕开 Clash 规则引擎，无需预设分流。")
            )
        }

        // 3) ClashVergeHUD Top Prepend Rule Providers (only predicts when mounted & active in Mihomo)
        if mountStatus == .ready {
            let orderedOverrideLanes: [RouteLane] = [.dedicated, .direct, .proxy]
            for lane in orderedOverrideLanes {
                if let hit = managedOverrides.first(where: { $0.lane == lane && overrideMatchesHost($0, host: host, isIPv4: isIPv4) }) {
                    var overrideNotes = notes
                    let resolved: (lane: RouteLane?, isRejected: Bool, exitDisplay: String, chain: [String])
                    switch lane {
                    case .dedicated:
                        if blockDedicatedUDP {
                            overrideNotes.insert(L10n.t("UDP blocked (prevents QUIC IP leaks)", "同步封禁 UDP（防 QUIC 漏真实 IP）"), at: 0)
                        }
                        let preferred = primaryDedicatedProxy ?? dedicatedProxyNames.sorted().first
                        let initialProxy: String
                        if let preferred, !preferred.isEmpty, (dedicatedProxyNames.contains(preferred) || proxies[preferred] != nil) {
                            initialProxy = preferred
                        } else {
                            initialProxy = resolvedMainGroup
                        }
                        resolved = resolveProxyChain(
                            initialProxy: initialProxy,
                            proxies: proxies,
                            dedicatedProxyNames: dedicatedProxyNames,
                            activeNode: activeNode,
                            mainSelectorGroupName: resolvedMainGroup
                        )
                    case .direct:
                        resolved = (.direct, false, "DIRECT", ["DIRECT"])
                    case .proxy:
                        resolved = resolveProxyChain(
                            initialProxy: resolvedMainGroup,
                            proxies: proxies,
                            dedicatedProxyNames: dedicatedProxyNames,
                            activeNode: activeNode,
                            mainSelectorGroupName: resolvedMainGroup
                        )
                    }
                    return RouteSimulationResult(
                        queriedHost: host,
                        predictedLane: resolved.lane,
                        isRejected: resolved.isRejected,
                        exitDisplay: resolved.exitDisplay,
                        proxyChain: resolved.chain,
                        matchedRuleText: hit.mihomoRuleLine,
                        ruleSourceLabel: L10n.t("ClashVergeHUD Top Rule (\(lane.providerName))", "ClashVergeHUD 置顶规则 (\(lane.providerName))"),
                        notes: overrideNotes,
                        existingOverride: hit
                    )
                }
            }
        }

        // 4) Live Mihomo /rules top-to-bottom evaluation
        var sawGeoIPCNBeforeHit = false
        var udpBlockedByAND = false

        for (offset, entry) in mihomoRules.enumerated() {
            if entry.extra?.disabled == true { continue }
            let rawType = (entry.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let upperType = rawType.uppercased()
            let payload = (entry.payload ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let proxy = (entry.proxy ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !upperType.isEmpty, !proxy.isEmpty else { continue }

            if upperType == "GEOIP" && payload.lowercased() == "cn" && !isIPv4 && !isIPv6 {
                sawGeoIPCNBeforeHit = true
                continue
            }

            // Handle AND rules: UDP-only blocks reject QUIC/UDP while letting normal TCP fall through
            if upperType == "AND" {
                if andRuleTargetsUDPOnly(payload) {
                    if andRuleMatchesHost(payload, host: host) && proxy.uppercased().hasPrefix("REJECT") {
                        udpBlockedByAND = true
                    }
                    continue
                }
            }

            if mihomoRuleMatches(type: upperType, payload: payload, host: host, isIPv4: isIPv4, isIPv6: isIPv6) {
                let resolved = resolveProxyChain(
                    initialProxy: proxy,
                    proxies: proxies,
                    dedicatedProxyNames: dedicatedProxyNames,
                    activeNode: activeNode,
                    mainSelectorGroupName: resolvedMainGroup
                )
                var ruleNotes = notes
                if udpBlockedByAND {
                    ruleNotes.insert(L10n.t("UDP blocked (prevents QUIC IP leaks)", "UDP 已拦截（防 QUIC 漏真实 IP）"), at: 0)
                }
                let isCatchAll = upperType == "MATCH" || (upperType == "DOMAINKEYWORD" && payload == ".") || (upperType == "DOMAIN-KEYWORD" && payload == ".")
                if isCatchAll && sawGeoIPCNBeforeHit && resolved.lane == .proxy {
                    ruleNotes.append(L10n.t("Resolves to DIRECT if DNS returns a CN IP (GeoIP CN)", "若域名实际解析为国内 IP，将提前命中 GeoIP CN 走直连"))
                }

                let idxNumber = (entry.index ?? offset) + 1
                let formattedRule = payload.isEmpty ? rawType : "\(rawType), \(payload)"
                let sourceText = isCatchAll
                    ? L10n.t("Clash Fallback Rule (#\(idxNumber))", "Clash 兜底规则 (#\(idxNumber))")
                    : L10n.t("Live Mihomo Rules (#\(idxNumber))", "Clash 实时规则表 (#\(idxNumber))")

                return RouteSimulationResult(
                    queriedHost: host,
                    predictedLane: resolved.lane,
                    isRejected: resolved.isRejected,
                    exitDisplay: resolved.exitDisplay,
                    proxyChain: resolved.chain,
                    matchedRuleText: formattedRule,
                    ruleSourceLabel: sourceText,
                    notes: ruleNotes,
                    existingOverride: exactOverride
                )
            }
        }

        // 5) Offline fallback if Mihomo /rules has not loaded yet
        if matchesSystemBypass(host: host, patterns: bypassSummary.systemBypassDomains) {
            return RouteSimulationResult(
                queriedHost: host,
                predictedLane: .direct,
                isRejected: false,
                exitDisplay: "DIRECT",
                proxyChain: ["DIRECT"],
                matchedRuleText: "system_proxy_bypass",
                ruleSourceLabel: L10n.t("System Proxy Bypass (verge.yaml)", "系统代理绕过白名单（verge.yaml）"),
                notes: [],
                existingOverride: exactOverride
            )
        }

        let fallbackExit = (!activeNode.isEmpty && activeNode != "…" && activeNode != "读取中…" && activeNode != "Loading…") ? activeNode : resolvedMainGroup
        return RouteSimulationResult(
            queriedHost: host,
            predictedLane: .proxy,
            isRejected: false,
            exitDisplay: fallbackExit,
            proxyChain: [resolvedMainGroup, fallbackExit].uniquedPreservingOrder(),
            matchedRuleText: "MATCH",
            ruleSourceLabel: L10n.t("Default Fallback Estimate", "默认规则推算"),
            notes: notes,
            existingOverride: exactOverride
        )
    }

    // MARK: - Proxy Chain & Rule Matching Helpers

    static func resolveProxyChain(
        initialProxy: String,
        proxies: [String: MihomoProxyEntry],
        dedicatedProxyNames: Set<String>,
        activeNode: String,
        mainSelectorGroupName: String = "Proxy"
    ) -> (lane: RouteLane?, isRejected: Bool, exitDisplay: String, chain: [String]) {
        var chain: [String] = [initialProxy]
        var current = initialProxy
        var visited: Set<String> = [initialProxy]

        while chain.count < 8,
              let next = proxies[current]?.now?.trimmingCharacters(in: .whitespacesAndNewlines),
              !next.isEmpty,
              !visited.contains(next) {
            chain.append(next)
            visited.insert(next)
            current = next
        }

        if current == mainSelectorGroupName,
           proxies[current]?.now == nil,
           !activeNode.isEmpty,
           activeNode != "…",
           activeNode != "读取中…",
           activeNode != "Loading…",
           !visited.contains(activeNode) {
            chain.append(activeNode)
            current = activeNode
        }

        if chain.contains(where: { $0.uppercased().hasPrefix("REJECT") }) {
            return (nil, true, "REJECT", chain)
        }
        if !dedicatedProxyNames.isEmpty && chain.contains(where: { dedicatedProxyNames.contains($0) }) {
            return (.dedicated, false, current, chain)
        }
        if current.uppercased() == "DIRECT" {
            return (.direct, false, "DIRECT", chain)
        }
        return (.proxy, false, current, chain)
    }

    private static func overrideMatchesHost(_ rule: RuleOverride, host: String, isIPv4: Bool) -> Bool {
        let val = rule.value.lowercased()
        switch rule.matchType {
        case .domain:
            return host == val
        case .domainSuffix:
            let clean = val.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return host == clean || host.hasSuffix("." + clean)
        case .ipCIDR:
            let bareIP = val.split(separator: "/", maxSplits: 1).first.map(String.init) ?? val
            if host == bareIP { return true }
            return isIPv4 && ClashConfigReader.isIPv4(host, containedInAnyCIDR: [rule.value])
        case .processPathRegex, .processName:
            return false
        }
    }

    private static func mihomoRuleMatches(type upperType: String, payload: String, host: String, isIPv4: Bool, isIPv6: Bool) -> Bool {
        let isIPLiteral = isIPv4 || isIPv6
        let lowerPayload = payload.lowercased()
        switch upperType {
        case "DOMAIN":
            guard !isIPLiteral else { return false }
            return host == lowerPayload
        case "DOMAINSUFFIX", "DOMAIN-SUFFIX":
            guard !isIPLiteral else { return false }
            let suffix = lowerPayload.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !suffix.isEmpty else { return false }
            return host == suffix || host.hasSuffix("." + suffix)
        case "DOMAINKEYWORD", "DOMAIN-KEYWORD":
            guard !isIPLiteral, !lowerPayload.isEmpty else { return false }
            return host.contains(lowerPayload)
        case "DOMAINREGEX", "DOMAIN-REGEX":
            guard !isIPLiteral, !payload.isEmpty,
                  let regex = try? NSRegularExpression(pattern: payload, options: [.caseInsensitive]) else {
                return false
            }
            let ns = host as NSString
            return regex.firstMatch(in: host, range: NSRange(location: 0, length: ns.length)) != nil
        case "IPCIDR", "IP-CIDR":
            guard isIPv4 else { return false }
            let cidr = payload.split(separator: ",", maxSplits: 1).first.map(String.init) ?? payload
            return ClashConfigReader.isIPv4(host, containedInAnyCIDR: [cidr])
        case "IPCIDR6", "IP-CIDR6":
            let cidr = lowerPayload.split(separator: ",", maxSplits: 1).first.map(String.init) ?? lowerPayload
            let bare = cidr.split(separator: "/", maxSplits: 1).first.map(String.init) ?? cidr
            return host == bare
        case "MATCH", "FINAL":
            return true
        default:
            return false
        }
    }

    private static func andRuleTargetsUDPOnly(_ payload: String) -> Bool {
        let lower = payload.lowercased().replacingOccurrences(of: " ", with: "")
        return lower.contains("(network,udp)")
    }

    private static func andRuleMatchesHost(_ payload: String, host: String) -> Bool {
        let lower = payload.lowercased()
        if let r = try? NSRegularExpression(pattern: "\\(domainsuffix,([^)]+)\\)", options: []) {
            let ns = lower as NSString
            for m in r.matches(in: lower, range: NSRange(location: 0, length: ns.length)) {
                let suffix = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                if host == suffix || host.hasSuffix("." + suffix) {
                    return true
                }
            }
        }
        if let r = try? NSRegularExpression(pattern: "\\(domain,([^)]+)\\)", options: []) {
            let ns = lower as NSString
            for m in r.matches(in: lower, range: NSRange(location: 0, length: ns.length)) {
                let dom = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                if host == dom {
                    return true
                }
            }
        }
        return false
    }

    private static func firstMatchingCIDR(ip: String, cidrs: [String]) -> String? {
        for cidr in cidrs where ClashConfigReader.isIPv4(ip, containedInAnyCIDR: [cidr]) {
            return cidr
        }
        return nil
    }

    static func matchesSystemBypass(host: String, patterns: [String]) -> Bool {
        for raw in patterns {
            let p = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !p.isEmpty else { continue }
            if p == host { return true }
            if p.hasPrefix("*.") {
                let suffix = String(p.dropFirst(2))
                if host == suffix || host.hasSuffix("." + suffix) {
                    return true
                }
            } else if p.hasSuffix(".*") {
                let prefix = String(p.dropLast(1))
                if host.hasPrefix(prefix) {
                    return true
                }
            } else if p.contains("/") && isIPv4Address(host) && ClashConfigReader.isIPv4(host, containedInAnyCIDR: [p]) {
                return true
            }
        }
        return false
    }

    private static func isIPv4Address(_ s: String) -> Bool {
        var addr = in_addr()
        return inet_pton(AF_INET, s, &addr) == 1
    }

    private static func isIPv6Address(_ s: String) -> Bool {
        guard s.contains(":") else { return false }
        var addr = in6_addr()
        return inet_pton(AF_INET6, s, &addr) == 1
    }
}

private extension Array where Element: Hashable {
    func uniquedPreservingOrder() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
