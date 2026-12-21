import Foundation

// MARK: - App Language Setting

enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case system = "system"
    case en = "en"
    case zhHans = "zh-Hans"

    var id: String { rawValue }
}

// MARK: - Persistent HUD Settings

struct HUDSettings: Codable, Equatable, Sendable {
    static let currentSchemaVersion: Int = 2

    static let defaultHighRiskKeywords: [String] = [
        "openai.com",
        "chatgpt.com",
        "oaistatic.com",
        "oaiusercontent.com",
        "claude.ai",
        "anthropic.com",
        "gemini.google.com",
        "chatgpt.app",
        "claude.app"
    ]

    var settingsSchemaVersion: Int = HUDSettings.currentSchemaVersion
    var appLanguage: AppLanguage = .system

    /// Optional 3rd lane for users with a dedicated / static residential proxy (e.g. for AI accounts).
    /// Disabled by default for a clean 2-lane (Proxy / Direct) out-of-the-box experience.
    var enableDedicatedLane: Bool = false
    var dedicatedProxyNames: [String] = []
    var dedicatedLaneLabel: String = ""
    var dedicatedBlockUDP: Bool = true

    /// Optional overrides for power users; empty = automatic detection.
    var mainSelectorGroupOverride: String = ""
    var preferredRegionFilter: String = ""
    var customSocketPath: String = ""

    var enableHighRiskGuard: Bool = false
    var autoPullbackHighRiskLeaks: Bool = true
    var strictKillUnresolvedLeaks: Bool = true
    var highRiskKeywords: [String] = HUDSettings.defaultHighRiskKeywords

    var enableExitIPDriftCheck: Bool = false
    var expectedDedicatedExitIP: String = ""
    var dedicatedExitProbeProxy: String = ""

    var enableQuotaAlert: Bool = true
    var lowQuotaPercentThreshold: Int = 15
    var lowQuotaGBThreshold: Double = 30.0
    var expiryWarningDays: Int = 7

    var enableSpikeAlert: Bool = true
    var spikeWindowSeconds: Int = 300
    var spikeThresholdMB: Int = 500

    var enableStaticIPExpiryAlert: Bool = false
    var staticIPCycleStartISO: String = ""
    var staticIPCycleDays: Int = 30
    var staticIPWarningDays: Int = 3
    var staticIPAutoRolloverIfAlive: Bool = true

    var enableStaticIPHealthCheck: Bool = false
    var hidePillInFullScreen: Bool = true
    var quietEdgePeekingMode: Bool = false

    static func normalizeKeyword(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = HUDSettings()

        let decodedSchema = try c.decodeIfPresent(Int.self, forKey: .settingsSchemaVersion)
        let isLegacyPreV2 = (decodedSchema == nil)
        settingsSchemaVersion = HUDSettings.currentSchemaVersion

        appLanguage = try c.decodeIfPresent(AppLanguage.self, forKey: .appLanguage) ?? d.appLanguage
        dedicatedProxyNames = try c.decodeIfPresent([String].self, forKey: .dedicatedProxyNames) ?? d.dedicatedProxyNames
        dedicatedLaneLabel = try c.decodeIfPresent(String.self, forKey: .dedicatedLaneLabel) ?? d.dedicatedLaneLabel
        dedicatedBlockUDP = try c.decodeIfPresent(Bool.self, forKey: .dedicatedBlockUDP) ?? d.dedicatedBlockUDP
        mainSelectorGroupOverride = try c.decodeIfPresent(String.self, forKey: .mainSelectorGroupOverride) ?? d.mainSelectorGroupOverride
        preferredRegionFilter = try c.decodeIfPresent(String.self, forKey: .preferredRegionFilter) ?? d.preferredRegionFilter
        customSocketPath = try c.decodeIfPresent(String.self, forKey: .customSocketPath) ?? d.customSocketPath

        enableHighRiskGuard = try c.decodeIfPresent(Bool.self, forKey: .enableHighRiskGuard) ?? (isLegacyPreV2 ? true : d.enableHighRiskGuard)
        autoPullbackHighRiskLeaks = try c.decodeIfPresent(Bool.self, forKey: .autoPullbackHighRiskLeaks) ?? d.autoPullbackHighRiskLeaks
        strictKillUnresolvedLeaks = try c.decodeIfPresent(Bool.self, forKey: .strictKillUnresolvedLeaks) ?? d.strictKillUnresolvedLeaks
        highRiskKeywords = try c.decodeIfPresent([String].self, forKey: .highRiskKeywords) ?? d.highRiskKeywords
        enableExitIPDriftCheck = try c.decodeIfPresent(Bool.self, forKey: .enableExitIPDriftCheck) ?? d.enableExitIPDriftCheck
        expectedDedicatedExitIP = try c.decodeIfPresent(String.self, forKey: .expectedDedicatedExitIP) ?? d.expectedDedicatedExitIP
        dedicatedExitProbeProxy = try c.decodeIfPresent(String.self, forKey: .dedicatedExitProbeProxy) ?? d.dedicatedExitProbeProxy
        enableQuotaAlert = try c.decodeIfPresent(Bool.self, forKey: .enableQuotaAlert) ?? d.enableQuotaAlert
        lowQuotaPercentThreshold = try c.decodeIfPresent(Int.self, forKey: .lowQuotaPercentThreshold) ?? d.lowQuotaPercentThreshold
        lowQuotaGBThreshold = try c.decodeIfPresent(Double.self, forKey: .lowQuotaGBThreshold) ?? d.lowQuotaGBThreshold
        expiryWarningDays = try c.decodeIfPresent(Int.self, forKey: .expiryWarningDays) ?? d.expiryWarningDays
        enableSpikeAlert = try c.decodeIfPresent(Bool.self, forKey: .enableSpikeAlert) ?? d.enableSpikeAlert
        spikeWindowSeconds = try c.decodeIfPresent(Int.self, forKey: .spikeWindowSeconds) ?? d.spikeWindowSeconds
        spikeThresholdMB = try c.decodeIfPresent(Int.self, forKey: .spikeThresholdMB) ?? d.spikeThresholdMB

        enableStaticIPExpiryAlert = try c.decodeIfPresent(Bool.self, forKey: .enableStaticIPExpiryAlert) ?? (isLegacyPreV2 ? true : d.enableStaticIPExpiryAlert)
        staticIPCycleStartISO = try c.decodeIfPresent(String.self, forKey: .staticIPCycleStartISO) ?? d.staticIPCycleStartISO
        staticIPCycleDays = try c.decodeIfPresent(Int.self, forKey: .staticIPCycleDays) ?? d.staticIPCycleDays
        staticIPWarningDays = try c.decodeIfPresent(Int.self, forKey: .staticIPWarningDays) ?? d.staticIPWarningDays
        staticIPAutoRolloverIfAlive = try c.decodeIfPresent(Bool.self, forKey: .staticIPAutoRolloverIfAlive) ?? d.staticIPAutoRolloverIfAlive
        enableStaticIPHealthCheck = try c.decodeIfPresent(Bool.self, forKey: .enableStaticIPHealthCheck) ?? (isLegacyPreV2 ? true : d.enableStaticIPHealthCheck)
        hidePillInFullScreen = try c.decodeIfPresent(Bool.self, forKey: .hidePillInFullScreen) ?? d.hidePillInFullScreen
        quietEdgePeekingMode = try c.decodeIfPresent(Bool.self, forKey: .quietEdgePeekingMode) ?? d.quietEdgePeekingMode

        if let explicitDedicated = try c.decodeIfPresent(Bool.self, forKey: .enableDedicatedLane) {
            enableDedicatedLane = explicitDedicated
        } else if isLegacyPreV2 {
            // Smooth upgrade for pre-v1.0 personal configs that already used the 3rd static lane.
            enableDedicatedLane = enableHighRiskGuard
                || enableStaticIPExpiryAlert
                || enableStaticIPHealthCheck
                || !staticIPCycleStartISO.isEmpty
                || !dedicatedProxyNames.isEmpty
        } else {
            enableDedicatedLane = d.enableDedicatedLane
        }
    }
}

struct HUDSettingsStore: Sendable {
    let fileURL: URL

    init(appSupportDir: URL = RuleOverrideManager.defaultAppSupportDir()) {
        self.fileURL = appSupportDir.appendingPathComponent("settings.json")
    }

    func load() -> HUDSettings {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(HUDSettings.self, from: data) else {
            return HUDSettings()
        }
        return decoded
    }

    func save(_ settings: HUDSettings) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: fileURL, options: .atomic)
    }
}

// MARK: - Universal Region-Aware Proxy Node Sorter

enum ProxyRegion: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case jp = "JP"
    case hk = "HK"
    case sg = "SG"
    case us = "US"
    case tw = "TW"
    case kr = "KR"
    case uk = "UK"
    case de = "DE"

    var id: String { rawValue }

    var flag: String {
        switch self {
        case .jp: return "🇯🇵"
        case .hk: return "🇭🇰"
        case .sg: return "🇸🇬"
        case .us: return "🇺🇸"
        case .tw: return "🇹🇼"
        case .kr: return "🇰🇷"
        case .uk: return "🇬🇧"
        case .de: return "🇩🇪"
        }
    }

    var shortNameZH: String {
        switch self {
        case .jp: return "日本"
        case .hk: return "香港"
        case .sg: return "新加坡"
        case .us: return "美国"
        case .tw: return "台湾"
        case .kr: return "韩国"
        case .uk: return "英国"
        case .de: return "德国"
        }
    }

    var shortNameEN: String { rawValue }
}

struct ProxyNodeItem: Identifiable, Equatable, Sendable {
    let name: String
    let type: String
    var isCurrent: Bool
    let region: ProxyRegion?
    let isFree: Bool
    var delayMs: Int?   // nil = untested, >0 = latency in ms, -1 = timeout/failed
    var isTesting: Bool

    var id: String { name }
}

enum ProxyNodeSorter {
    private static let infoKeywords: [String] = [
        "剩余流量", "套餐到期", "距离下次重置", "过期时间", "官网", "更新订阅",
        "traffic", "expire", "remaining", "reset"
    ]

    static func detectRegion(_ name: String) -> ProxyRegion? {
        if name.contains("🇯🇵") || name.contains("日本") || name.localizedCaseInsensitiveContains("japan") || name.localizedCaseInsensitiveContains("tokyo") || name.localizedCaseInsensitiveContains("osaka") || matchesCode(name, "JP") {
            return .jp
        }
        if name.contains("🇭🇰") || name.contains("香港") || name.localizedCaseInsensitiveContains("hong kong") || name.localizedCaseInsensitiveContains("hongkong") || matchesCode(name, "HK") {
            return .hk
        }
        if name.contains("🇸🇬") || name.contains("新加坡") || name.contains("狮城") || name.localizedCaseInsensitiveContains("singapore") || matchesCode(name, "SG") {
            return .sg
        }
        if name.contains("🇺🇸") || name.contains("🇺🇲") || name.contains("美国") || name.localizedCaseInsensitiveContains("united states") || name.localizedCaseInsensitiveContains("america") || name.localizedCaseInsensitiveContains("silicon") || name.localizedCaseInsensitiveContains("los angeles") || name.localizedCaseInsensitiveContains("seattle") || matchesCode(name, "US") {
            return .us
        }
        if name.contains("🇹🇼") || name.contains("台湾") || name.contains("台北") || name.localizedCaseInsensitiveContains("taiwan") || matchesCode(name, "TW") {
            return .tw
        }
        if name.contains("🇰🇷") || name.contains("韩国") || name.localizedCaseInsensitiveContains("korea") || name.localizedCaseInsensitiveContains("seoul") || matchesCode(name, "KR") {
            return .kr
        }
        if name.contains("🇬🇧") || name.contains("英国") || name.localizedCaseInsensitiveContains("united kingdom") || name.localizedCaseInsensitiveContains("london") || matchesCode(name, "UK") || matchesCode(name, "GB") {
            return .uk
        }
        if name.contains("🇩🇪") || name.contains("德国") || name.localizedCaseInsensitiveContains("germany") || name.localizedCaseInsensitiveContains("frankfurt") || matchesCode(name, "DE") {
            return .de
        }
        return nil
    }

    private static func matchesCode(_ name: String, _ code: String) -> Bool {
        name.range(of: "(^|[^A-Za-z])\(code)([0-9]|[^A-Za-z]|$)", options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isInfoOrMetaNode(_ name: String) -> Bool {
        let lower = name.lowercased()
        return infoKeywords.contains(where: { lower.contains($0) })
    }

    static func isFreeNode(_ name: String) -> Bool {
        name.contains("免费") || name.localizedCaseInsensitiveContains("free")
    }

    static func isDownloadOnlyNode(_ name: String) -> Bool {
        name.contains("下载专用") || name.localizedCaseInsensitiveContains("x0.01") || name.localizedCaseInsensitiveContains("download")
    }

    /// Extracts regions present in the current subscription in stable canonical order.
    static func availableRegions(from rawNames: [String]) -> [ProxyRegion] {
        let present = Set(rawNames.compactMap { name -> ProxyRegion? in
            let upper = name.uppercased()
            guard upper != "DIRECT", upper != "REJECT", !isInfoOrMetaNode(name) else { return nil }
            return detectRegion(name)
        })
        return ProxyRegion.allCases.filter { present.contains($0) }
    }

    /// Selects eligible nodes (excluding DIRECT/REJECT/info/download-only) for 1-click "Switch to Fastest".
    static func eligibleFastestCandidates(from rawNames: [String], region: ProxyRegion? = nil) -> [String] {
        let valid = rawNames.filter { name in
            let upper = name.uppercased()
            guard upper != "DIRECT", upper != "REJECT", !isInfoOrMetaNode(name) else { return false }
            if let region {
                return detectRegion(name) == region
            }
            return true
        }
        let nonFree = valid.filter { !isFreeNode($0) }
        let prime = nonFree.filter { !isDownloadOnlyNode($0) }
        if !prime.isEmpty { return Array(prime.prefix(24)) }
        if !nonFree.isEmpty { return Array(nonFree.prefix(24)) }
        return Array(valid.prefix(24))
    }

    /// Keeps subscription order stable (hoisting preferred region first when selected, and hoisting
    /// active node to row 0 whenever it would otherwise fall below the initial viewport).
    static func sortCandidateNames(
        _ rawNames: [String],
        currentNode: String,
        preferredRegion: ProxyRegion? = nil
    ) -> [String] {
        let filtered = rawNames.filter { name in
            let upper = name.uppercased()
            if upper == "REJECT" { return false }
            if upper == "DIRECT" && name != currentNode { return false }
            if isInfoOrMetaNode(name) && name != currentNode { return false }
            return true
        }

        var ordered: [String]
        if let preferredRegion {
            var regionPaid: [String] = []
            var regionFree: [String] = []
            var others: [String] = []
            for name in filtered {
                if detectRegion(name) == preferredRegion {
                    if isFreeNode(name) {
                        regionFree.append(name)
                    } else {
                        regionPaid.append(name)
                    }
                } else {
                    others.append(name)
                }
            }
            ordered = regionPaid + regionFree + others
        } else {
            ordered = filtered
        }

        if let idx = ordered.firstIndex(of: currentNode), idx >= 5 {
            let cur = ordered.remove(at: idx)
            ordered.insert(cur, at: 0)
        }
        return ordered
    }
}

// MARK: - Auto-Pullback Short-Backoff Retry & Verification State Machine

enum AutoPullbackEligibility: Equatable, Sendable {
    case allowed
    case pendingVerification
    case inBackoff(remainingSeconds: TimeInterval)
    case exhausted
}

struct AutoPullbackVerificationOutcome: Equatable, Sendable {
    var verifiedHealedIDs: [String] = []
    var stillLeakingWillRetryIDs: [String] = []
    var persistentlyFailedIDs: [String] = []
}

struct AutoPullbackRetryTracker: Sendable {
    static let defaultBackoffIntervals: [TimeInterval] = [15, 60, 300]
    static let defaultMaxAttempts: Int = 3

    struct Entry: Equatable, Sendable {
        var displayLabel: String
        var attempts: Int
        var lastAttemptAt: Date
        var nextRetryAt: Date
        var pendingVerification: Bool
        var isPersistentlyFailed: Bool
    }

    private(set) var entries: [String: Entry] = [:]
    var backoffIntervals: [TimeInterval] = AutoPullbackRetryTracker.defaultBackoffIntervals
    var maxAttempts: Int = AutoPullbackRetryTracker.defaultMaxAttempts

    var hasPersistentFailures: Bool {
        entries.values.contains(where: \.isPersistentlyFailed)
    }

    var primaryPersistentFailureLabel: String? {
        entries
            .values
            .filter(\.isPersistentlyFailed)
            .sorted { $0.lastAttemptAt > $1.lastAttemptAt }
            .first?
            .displayLabel
    }

    func eligibility(for targetID: String, now: Date) -> AutoPullbackEligibility {
        guard let entry = entries[targetID] else { return .allowed }
        if entry.pendingVerification {
            return .pendingVerification
        }
        if entry.isPersistentlyFailed || entry.attempts >= maxAttempts {
            return .exhausted
        }
        let remaining = entry.nextRetryAt.timeIntervalSince(now)
        if remaining > 0 {
            return .inBackoff(remainingSeconds: remaining)
        }
        return .allowed
    }

    mutating func recordAttemptStarted(targetID: String, displayLabel: String, now: Date) {
        let nextAttempts = (entries[targetID]?.attempts ?? 0) + 1
        let idx = min(max(0, nextAttempts - 1), max(0, backoffIntervals.count - 1))
        let backoff = backoffIntervals.isEmpty ? 15 : backoffIntervals[idx]
        entries[targetID] = Entry(
            displayLabel: displayLabel,
            attempts: nextAttempts,
            lastAttemptAt: now,
            nextRetryAt: now.addingTimeInterval(backoff),
            pendingVerification: false,
            isPersistentlyFailed: false
        )
    }

    mutating func markPendingVerification(targetID: String) {
        guard var entry = entries[targetID] else { return }
        entry.pendingVerification = true
        entries[targetID] = entry
    }

    mutating func markCommitFailed(targetID: String) -> Bool {
        guard var entry = entries[targetID] else { return false }
        entry.pendingVerification = false
        if entry.attempts >= maxAttempts {
            entry.isPersistentlyFailed = true
        }
        entries[targetID] = entry
        return entry.isPersistentlyFailed
    }

    /// Verifies targets that finished an auto-pullback commit against the live leaking set
    /// observed on the subsequent `/connections` poll.
    mutating func verifyPending(activeLeakingTargetIDs: Set<String>, now: Date) -> AutoPullbackVerificationOutcome {
        var outcome = AutoPullbackVerificationOutcome()
        let pendingIDs = entries.compactMap { $0.value.pendingVerification ? $0.key : nil }.sorted()
        for id in pendingIDs {
            guard var entry = entries[id] else { continue }
            entry.pendingVerification = false
            if activeLeakingTargetIDs.contains(id) {
                if entry.attempts >= maxAttempts {
                    entry.isPersistentlyFailed = true
                    entries[id] = entry
                    outcome.persistentlyFailedIDs.append(id)
                } else {
                    entries[id] = entry
                    outcome.stillLeakingWillRetryIDs.append(id)
                }
            } else {
                entries.removeValue(forKey: id)
                outcome.verifiedHealedIDs.append(id)
            }
        }

        // Prune stale non-persistent entries older than 30 minutes
        if entries.count > 48 {
            entries = entries.filter { _, e in
                e.isPersistentlyFailed || e.pendingVerification || now.timeIntervalSince(e.lastAttemptAt) < 1800
            }
        }
        return outcome
    }

    mutating func clear(targetID: String) {
        entries.removeValue(forKey: targetID)
    }

    mutating func clearAll() {
        entries.removeAll()
    }
}

// MARK: - Dedicated Proxy 2-Strike Health Tracker (Zero False Alarm on Single Jitter)

struct StaticIPHealthCheckOutcome: Equatable, Sendable {
    let isUnhealthy: Bool
    let latestLatencyMs: Int?
    let shouldRetrySoon: Bool
    let shouldNotifyOutage: Bool
}

struct StaticIPHealthTracker: Sendable {
    private(set) var consecutiveFailures: Int = 0
    private(set) var isUnhealthy: Bool = false
    private(set) var latestLatencyMs: Int? = nil
    private var lastOutageNotificationDate: Date = .distantPast
    var outageNotificationCooldownSeconds: TimeInterval = 1800

    mutating func reset() {
        consecutiveFailures = 0
        isUnhealthy = false
        latestLatencyMs = nil
    }

    mutating func clearFailureStreak() {
        consecutiveFailures = 0
    }

    mutating func recordProbe(delayMs: Int?, now: Date) -> StaticIPHealthCheckOutcome {
        if let ms = delayMs, ms > 0 {
            consecutiveFailures = 0
            isUnhealthy = false
            latestLatencyMs = ms
            return StaticIPHealthCheckOutcome(
                isUnhealthy: false,
                latestLatencyMs: ms,
                shouldRetrySoon: false,
                shouldNotifyOutage: false
            )
        }

        consecutiveFailures += 1
        if consecutiveFailures == 1 {
            // Single transient glitch -> schedule 1 quick verification retry without alarming yet
            return StaticIPHealthCheckOutcome(
                isUnhealthy: isUnhealthy,
                latestLatencyMs: latestLatencyMs,
                shouldRetrySoon: true,
                shouldNotifyOutage: false
            )
        }

        isUnhealthy = true
        latestLatencyMs = -1
        let shouldNotify = now.timeIntervalSince(lastOutageNotificationDate) >= outageNotificationCooldownSeconds
        if shouldNotify {
            lastOutageNotificationDate = now
        }
        return StaticIPHealthCheckOutcome(
            isUnhealthy: true,
            latestLatencyMs: -1,
            shouldRetrySoon: false,
            shouldNotifyOutage: shouldNotify
        )
    }
}

// MARK: - Triple Active Alert Guard Engine

enum AlertEventKind: Equatable, Sendable {
    case highRiskLeak(appName: String, host: String, exitNode: String)
    case lowQuota(remainingGB: Double, remainingPercent: Int)
    case expiringSoon(daysRemaining: Int)
    case proxyTrafficSpike(appName: String, bytesInWindow: Int64)
    case staticIPExpiringSoon(daysRemaining: Int, expireDateText: String)
    case staticIPExpired(expireDateText: String)
}

struct AlertEvent: Equatable, Sendable {
    let kind: AlertEventKind
    let title: String
    let body: String
    let isCritical: Bool
}

struct StaticIPExpiryStatus: Equatable, Sendable {
    let cycleStartISO: String
    let cycleEndISO: String
    let endDateShortText: String
    let daysRemaining: Int
    let isWarningSoon: Bool
    let isExpired: Bool
    let needsAliveProbeForRollover: Bool
}

struct QuotaGuardStatus: Equatable, Sendable {
    var isLowQuota: Bool = false
    var isExpiringSoon: Bool = false
    var daysUntilExpiry: Int? = nil
    var staticIPStatus: StaticIPExpiryStatus? = nil

    var hasWarning: Bool {
        isLowQuota
            || isExpiringSoon
            || (staticIPStatus?.isWarningSoon == true)
            || (staticIPStatus?.isExpired == true)
    }
}

struct ProxyConnectionSample: Equatable, Sendable {
    let id: String
    let baseAppName: String
    let host: String
    let processPath: String
    let rawProcess: String
    let lane: RouteLane
    let isRejected: Bool
    let exitNode: String
    let totalBytes: Int64
}

struct AlertEvaluationResult: Equatable, Sendable {
    let events: [AlertEvent]
    let leakingConnectionIDs: Set<String>
    let spikingAppBytes: [String: Int64]
    let quotaStatus: QuotaGuardStatus
}

struct AlertGuardEngine: Sendable {
    private struct TimeBucket: Sendable {
        var epochSecond: Int64
        var bytes: Int64
    }

    var settings: HUDSettings
    var leakCooldownSeconds: TimeInterval = 600
    var quotaCooldownSeconds: TimeInterval = 21_600
    var spikeCooldownSeconds: TimeInterval = 900

    private var hasRecordedInitialBaseline: Bool = false
    private var lastBytesByConnID: [String: Int64] = [:]
    private var lastSeenByConnID: [String: Date] = [:]
    private var appBuckets: [String: [TimeBucket]] = [:]
    private var cooldownUntilByKey: [String: Date] = [:]

    init(settings: HUDSettings = HUDSettings()) {
        self.settings = settings
    }

    mutating func updateSettings(_ next: HUDSettings) {
        let quotaThresholdChanged =
            next.lowQuotaPercentThreshold != settings.lowQuotaPercentThreshold
            || next.lowQuotaGBThreshold != settings.lowQuotaGBThreshold
            || next.expiryWarningDays != settings.expiryWarningDays
            || next.staticIPCycleStartISO != settings.staticIPCycleStartISO
            || next.staticIPCycleDays != settings.staticIPCycleDays
            || next.staticIPWarningDays != settings.staticIPWarningDays
            || next.enableStaticIPExpiryAlert != settings.enableStaticIPExpiryAlert
            || next.enableDedicatedLane != settings.enableDedicatedLane
        let spikeThresholdChanged =
            next.spikeThresholdMB != settings.spikeThresholdMB
            || next.spikeWindowSeconds != settings.spikeWindowSeconds
        let guardChanged =
            next.highRiskKeywords != settings.highRiskKeywords
            || next.enableDedicatedLane != settings.enableDedicatedLane
            || (next.enableHighRiskGuard && !settings.enableHighRiskGuard)

        self.settings = next

        if quotaThresholdChanged {
            cooldownUntilByKey.removeValue(forKey: "quota|low")
            cooldownUntilByKey.removeValue(forKey: "quota|expire")
            cooldownUntilByKey.removeValue(forKey: "staticip|expire")
        }
        if spikeThresholdChanged {
            for key in cooldownUntilByKey.keys where key.hasPrefix("spike|") {
                cooldownUntilByKey.removeValue(forKey: key)
            }
        }
        if guardChanged {
            for key in cooldownUntilByKey.keys where key.hasPrefix("leak|") {
                cooldownUntilByKey.removeValue(forKey: key)
            }
        }
    }

    mutating func clearLeakCooldown(appName: String, host: String) {
        let key = "leak|\(appName)|\(host.lowercased())"
        cooldownUntilByKey.removeValue(forKey: key)
    }

    private static let publicDomainSuffixes: Set<String> = [
        "co.jp", "ne.jp", "or.jp", "ac.jp", "go.jp",
        "com.cn", "net.cn", "org.cn", "gov.cn", "edu.cn",
        "co.uk", "org.uk", "ac.uk", "gov.uk",
        "com.au", "net.au", "org.au",
        "com.hk", "com.tw", "com.sg", "co.kr", "com.br", "com.in", "com.mx", "com.nz",
        "cloud.goog", "appspot.com", "cloudfront.net", "amazonaws.com",
        "azureedge.net", "azurefd.net", "github.io", "pages.dev",
        "workers.dev", "vercel.app", "netlify.app"
    ]

    /// Returns the most specific high-risk parent domain from the user's watchlist that safely
    /// covers `host` for automatic `DOMAIN-SUFFIX` escalation. Never returns public suffixes,
    /// single-label TLDs, app bundle names (`.app`), or domains not present in `keywords`.
    static func safeHighRiskParentDomain(
        for host: String,
        keywords: [String] = HUDSettings.defaultHighRiskKeywords
    ) -> String? {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !h.isEmpty,
              ExitIPDriftChecker.normalizeValidIP(h) == nil else {
            return nil
        }

        var bestMatch: String? = nil
        for rawKw in keywords {
            let kw = HUDSettings.normalizeKeyword(rawKw)
            guard !kw.isEmpty,
                  !kw.contains("/"),
                  !kw.hasSuffix(".app"),
                  kw.contains(".") else {
                continue
            }
            let labels = kw.split(separator: ".", omittingEmptySubsequences: false)
            guard labels.count >= 2,
                  labels.allSatisfy({ !$0.isEmpty }),
                  !publicDomainSuffixes.contains(kw) else {
                continue
            }
            if h == kw || h.hasSuffix("." + kw) {
                if let current = bestMatch {
                    if kw.count > current.count {
                        bestMatch = kw
                    }
                } else {
                    bestMatch = kw
                }
            }
        }
        return bestMatch
    }

    /// Selects active leaking connection IDs that should be immediately terminated (Fail-Closed)
    /// because they are not being atomically pulled back in the current tick.
    static func selectStrictKillConnectionIDs(
        leakingConnectionIDs: Set<String>,
        scheduledAutoPullbackConnectionIDs: Set<String>,
        guardActive: Bool,
        strictKillEnabled: Bool
    ) -> [String] {
        guard guardActive, strictKillEnabled, !leakingConnectionIDs.isEmpty else {
            return []
        }
        return leakingConnectionIDs.subtracting(scheduledAutoPullbackConnectionIDs).sorted()
    }

    /// Selects active Dedicated-lane connection IDs to terminate (Fail-Closed)
    /// while the dedicated exit IP is verified to have drifted from the expected IP.
    /// Exempts HUD self-probe requests so recovery checks can still complete.
    static func selectDriftKillConnectionIDs(
        samples: [ProxyConnectionSample],
        driftKillActive: Bool,
        probeHosts: Set<String> = ExitIPDriftChecker.probeHostnames
    ) -> [String] {
        guard driftKillActive, !samples.isEmpty else { return [] }
        return samples.compactMap { sample in
            guard sample.lane == .dedicated, !sample.isRejected else { return nil }
            let host = sample.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let proc = sample.rawProcess.lowercased()
            let procPath = sample.processPath.lowercased()
            let isHUDProbe = probeHosts.contains(host)
                && (proc.isEmpty || proc.contains("clashvergehud") || procPath.contains("clashvergehud.app"))
            return isHUDProbe ? nil : sample.id
        }.sorted()
    }

    /// Strict exact/subdomain match used before silently auto-writing a permanent Dedicated-lane domain rule.
    static func isStrictHighRiskDomain(
        host: String,
        keywords: [String] = HUDSettings.defaultHighRiskKeywords
    ) -> Bool {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !h.isEmpty else { return false }
        for rawKw in keywords {
            let kw = HUDSettings.normalizeKeyword(rawKw)
            guard !kw.isEmpty, !kw.contains("/") else { continue }
            if kw.contains(".") {
                if h == kw || h.hasSuffix("." + kw) {
                    return true
                }
            } else if kw.contains("-") {
                // Multi-segment host prefixes (matches foo-bar.* or *-foo-bar.*)
                let firstLabel = h.split(separator: ".").first.map(String.init) ?? ""
                if firstLabel == kw || firstLabel.hasSuffix("-" + kw) || firstLabel.hasPrefix(kw + "-") {
                    return true
                }
            }
        }
        return false
    }

    private static let genericSharedRuntimes: Set<String> = [
        "python", "python3", "node", "nodejs", "curl", "wget", "bash", "zsh", "sh",
        "ruby", "java", "go", "git", "ssh", "uv", "deno", "bun", "perl", "php",
        "osascript", "swift"
    ]

    /// Safe process check for automatic `.app` pullback: allows dedicated `.app` bundles and
    /// dedicated AI binaries while blocking generic shared runtimes like `python3`/`node`.
    static func isSafeAutoAppProcess(
        rawProcess: String,
        processPath: String,
        keywords: [String] = HUDSettings.defaultHighRiskKeywords
    ) -> Bool {
        let pp = processPath.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if pp.contains(".app/") || pp.hasSuffix(".app") {
            return true
        }
        let rp = rawProcess.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !rp.isEmpty else { return false }
        if genericSharedRuntimes.contains(rp) || rp.hasPrefix("python3.") || rp.hasPrefix("python2.") {
            return false
        }
        for rawKw in keywords {
            let kw = HUDSettings.normalizeKeyword(rawKw)
            guard !kw.isEmpty else { continue }
            if kw.hasSuffix(".app") {
                let bare = String(kw.dropLast(4))
                if !bare.isEmpty && rp == bare { return true }
            } else if kw.contains("/") {
                if pp.contains(kw) { return true }
            } else if !kw.contains(".") {
                if rp == kw || pp.contains("/\(kw)/") || pp.contains("/.\(kw)/") { return true }
            }
        }
        return false
    }

    static func isHighRiskTarget(
        host: String,
        processPath: String,
        rawProcess: String,
        keywords: [String] = HUDSettings.defaultHighRiskKeywords
    ) -> Bool {
        let h = host.lowercased()
        let pp = processPath.lowercased()
        let rp = rawProcess.lowercased()

        for rawKw in keywords {
            let kw = HUDSettings.normalizeKeyword(rawKw)
            guard !kw.isEmpty else { continue }

            if kw.hasSuffix(".app") {
                let bareApp = String(kw.dropLast(4))
                if pp.contains("/\(kw)/")
                    || pp.hasSuffix("/\(kw)")
                    || (!bareApp.isEmpty && rp == bareApp)
                    || h == kw
                    || h.hasSuffix("." + kw) {
                    return true
                }
            } else if kw.contains("/") {
                if pp.contains(kw) {
                    return true
                }
            } else if kw.contains(".") {
                if h == kw || h.hasSuffix("." + kw) || h.contains(kw) {
                    return true
                }
            } else {
                if rp == kw
                    || pp.contains("/\(kw)/")
                    || pp.contains("/.\(kw)/")
                    || pp.contains("/\(kw).app/")
                    || pp.contains(kw)
                    || h == kw
                    || h.hasPrefix(kw + ".")
                    || h.contains("." + kw + ".")
                    || (kw.contains("-") && h.contains(kw)) {
                    return true
                }
            }
        }
        return false
    }

    private var dedicatedLabel: String {
        let trimmed = settings.dedicatedLaneLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? RouteLane.dedicated.title : trimmed
    }

    mutating func evaluate(
        connections: [ProxyConnectionSample],
        quota: QuotaInfo,
        now: Date
    ) -> AlertEvaluationResult {
        var events: [AlertEvent] = []
        var leakingIDs: Set<String> = []

        // 1) High-Risk AI Route Leak Guard (active only when Dedicated Lane + Guard are enabled)
        let guardActive = settings.enableDedicatedLane && settings.enableHighRiskGuard
        for sample in connections {
            let isLeak = guardActive
                && !sample.isRejected
                && sample.lane != .dedicated
                && Self.isHighRiskTarget(
                    host: sample.host,
                    processPath: sample.processPath,
                    rawProcess: sample.rawProcess,
                    keywords: settings.highRiskKeywords
                )
            if isLeak {
                leakingIDs.insert(sample.id)
                let key = "leak|\(sample.baseAppName)|\(sample.host.lowercased())"
                if shouldFire(key: key, now: now, cooldown: leakCooldownSeconds) {
                    events.append(AlertEvent(
                        kind: .highRiskLeak(appName: sample.baseAppName, host: sample.host, exitNode: sample.exitNode),
                        title: L10n.t("AI Route Leak Alert", "高危 AI 走偏告警"),
                        body: L10n.t(
                            "\(sample.baseAppName) accessed \(sample.host) via \(sample.exitNode) instead of \(dedicatedLabel).",
                            "\(sample.baseAppName) 访问 \(sample.host) 走了 \(sample.exitNode)，未进入\(dedicatedLabel)。"
                        ),
                        isCritical: true
                    ))
                }
            }
        }

        // 2) Rolling 5-Minute Proxy Traffic Spike Guard
        let spikingAppBytes = recordTrafficAndDetectSpikes(connections: connections, now: now, emittedEvents: &events)

        // 3) Low Quota (< pct% OR < GB) & Expiry Guard
        let quotaStatus = evaluateQuota(quota, now: now, emittedEvents: &events)

        return AlertEvaluationResult(
            events: events,
            leakingConnectionIDs: leakingIDs,
            spikingAppBytes: spikingAppBytes,
            quotaStatus: quotaStatus
        )
    }

    private mutating func recordTrafficAndDetectSpikes(
        connections: [ProxyConnectionSample],
        now: Date,
        emittedEvents: inout [AlertEvent]
    ) -> [String: Int64] {
        let nowSec = Int64(floor(now.timeIntervalSince1970))
        let windowSec = Int64(max(30, settings.spikeWindowSeconds))
        let cutoffSec = nowSec - windowSec

        if !hasRecordedInitialBaseline {
            hasRecordedInitialBaseline = true
            for sample in connections {
                lastBytesByConnID[sample.id] = max(0, sample.totalBytes)
                lastSeenByConnID[sample.id] = now
            }
            return [:]
        }

        for sample in connections {
            let currentBytes = max(0, sample.totalBytes)
            let prevBytes = lastBytesByConnID[sample.id] ?? 0
            let delta = max(0, currentBytes - prevBytes)
            lastBytesByConnID[sample.id] = max(prevBytes, currentBytes)
            lastSeenByConnID[sample.id] = now

            if delta > 0 && sample.lane != .direct && !sample.isRejected {
                var buckets = appBuckets[sample.baseAppName] ?? []
                if let lastIdx = buckets.indices.last, buckets[lastIdx].epochSecond == nowSec {
                    buckets[lastIdx].bytes += delta
                } else {
                    buckets.append(TimeBucket(epochSecond: nowSec, bytes: delta))
                }
                appBuckets[sample.baseAppName] = buckets
            }
        }

        // Prune stale connection byte watermarks (>10 min inactive)
        for (id, seen) in lastSeenByConnID where now.timeIntervalSince(seen) > 600 {
            lastSeenByConnID.removeValue(forKey: id)
            lastBytesByConnID.removeValue(forKey: id)
        }

        // Prune expired sliding-window buckets and check thresholds
        let thresholdBytes = Int64(max(1, settings.spikeThresholdMB)) * 1_048_576
        var spiking: [String: Int64] = [:]

        for (app, buckets) in appBuckets {
            let activeBuckets = buckets.filter { $0.epochSecond > cutoffSec }
            if activeBuckets.isEmpty {
                appBuckets.removeValue(forKey: app)
                continue
            }
            appBuckets[app] = activeBuckets

            guard settings.enableSpikeAlert else { continue }
            let totalInWindow = activeBuckets.reduce(Int64(0)) { $0 + $1.bytes }
            if totalInWindow > thresholdBytes {
                spiking[app] = totalInWindow
                let key = "spike|\(app)"
                if shouldFire(key: key, now: now, cooldown: spikeCooldownSeconds) {
                    let windowMin = max(1, settings.spikeWindowSeconds / 60)
                    emittedEvents.append(AlertEvent(
                        kind: .proxyTrafficSpike(appName: app, bytesInWindow: totalInWindow),
                        title: L10n.t("Proxy Traffic Spike", "代理流量暴增提醒"),
                        body: L10n.t(
                            "\(app) used \(formatBytes(totalInWindow)) over proxy in \(windowMin) min.",
                            "\(app) 在 \(windowMin) 分钟内消耗了 \(formatBytes(totalInWindow)) 代理流量，请确认是否有后台偷跑。"
                        ),
                        isCritical: false
                    ))
                }
            }
        }

        return spiking
    }

    // MARK: - Dedicated Proxy Cycle & Auto-Rollover Helpers

    static func parseISODate(_ iso: String, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        let parts = iso.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]),
              (2020...2100).contains(y),
              (1...12).contains(m),
              (1...31).contains(d) else {
            return nil
        }
        var cal = calendar
        cal.timeZone = TimeZone.current
        var comps = DateComponents()
        comps.calendar = cal
        comps.year = y
        comps.month = m
        comps.day = d
        comps.hour = 0
        comps.minute = 0
        comps.second = 0
        guard let date = cal.date(from: comps) else { return nil }
        let check = cal.dateComponents([.year, .month, .day], from: date)
        guard check.year == y && check.month == m && check.day == d else {
            return nil
        }
        return date
    }

    static func formatISODate(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        var cal = calendar
        cal.timeZone = TimeZone.current
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
    }

    static func formatShortMonthDay(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        var cal = calendar
        cal.timeZone = TimeZone.current
        let comps = cal.dateComponents([.month, .day], from: date)
        return String(format: "%02d-%02d", comps.month ?? 1, comps.day ?? 1)
    }

    static func computeStaticIPStatus(
        settings: HUDSettings,
        now: Date,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> StaticIPExpiryStatus? {
        guard settings.enableDedicatedLane else { return nil }
        var cal = calendar
        cal.timeZone = TimeZone.current
        guard let startDate = parseISODate(settings.staticIPCycleStartISO, calendar: cal) else {
            return nil
        }
        let cycleDays = max(1, settings.staticIPCycleDays)
        guard let endDate = cal.date(byAdding: .day, value: cycleDays, to: startDate) else {
            return nil
        }

        let startOfToday = cal.startOfDay(for: now)
        let daysLeft = cal.dateComponents([.day], from: startOfToday, to: endDate).day ?? 0
        let isExpired = startOfToday >= endDate
        let isWarningSoon = settings.enableStaticIPExpiryAlert
            && !isExpired
            && daysLeft <= max(1, settings.staticIPWarningDays)
        let needsProbe = settings.enableStaticIPExpiryAlert
            && settings.staticIPAutoRolloverIfAlive
            && isExpired

        return StaticIPExpiryStatus(
            cycleStartISO: formatISODate(startDate, calendar: cal),
            cycleEndISO: formatISODate(endDate, calendar: cal),
            endDateShortText: formatShortMonthDay(endDate, calendar: cal),
            daysRemaining: daysLeft,
            isWarningSoon: isWarningSoon,
            isExpired: settings.enableStaticIPExpiryAlert && isExpired,
            needsAliveProbeForRollover: needsProbe
        )
    }

    /// Advances the cycle start date in exact `cycleDays` increments so the new cycle end is strictly after today.
    static func rolledOverCycleStartISO(
        currentStartISO: String,
        cycleDays: Int,
        now: Date,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> String? {
        var cal = calendar
        cal.timeZone = TimeZone.current
        guard let start = parseISODate(currentStartISO, calendar: cal) else { return nil }
        let step = max(1, cycleDays)
        let startOfToday = cal.startOfDay(for: now)
        let elapsed = cal.dateComponents([.day], from: start, to: startOfToday).day ?? 0
        guard elapsed >= step else {
            return formatISODate(start, calendar: cal)
        }
        let cyclesToAdvance = elapsed / step
        guard var nextStart = cal.date(byAdding: .day, value: cyclesToAdvance * step, to: start) else {
            return nil
        }
        while let end = cal.date(byAdding: .day, value: step, to: nextStart), end <= startOfToday {
            nextStart = end
        }
        return formatISODate(nextStart, calendar: cal)
    }

    mutating func evaluateQuotaOnly(
        _ quota: QuotaInfo,
        now: Date
    ) -> (status: QuotaGuardStatus, events: [AlertEvent]) {
        var events: [AlertEvent] = []
        let status = evaluateQuota(quota, now: now, emittedEvents: &events)
        return (status, events)
    }

    private mutating func evaluateQuota(
        _ quota: QuotaInfo,
        now: Date,
        emittedEvents: inout [AlertEvent]
    ) -> QuotaGuardStatus {
        var status = QuotaGuardStatus()
        let subName = quota.profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Proxy" : quota.profileName

        if let exp = quota.expireDate {
            let remainingSeconds = exp.timeIntervalSince(now)
            let days = Int(ceil(remainingSeconds / 86_400.0))
            status.daysUntilExpiry = days
            if settings.enableQuotaAlert && remainingSeconds < Double(settings.expiryWarningDays) * 86_400.0 {
                status.isExpiringSoon = true
            }
        }

        if settings.enableQuotaAlert && quota.totalBytes > 0 {
            let pct = quota.remainingRatio * 100.0
            if pct < Double(settings.lowQuotaPercentThreshold) || quota.remainingGB < settings.lowQuotaGBThreshold {
                status.isLowQuota = true
            }
        }

        if status.isLowQuota {
            let pctInt = Int(round(quota.remainingRatio * 100))
            if shouldFire(key: "quota|low", now: now, cooldown: quotaCooldownSeconds) {
                emittedEvents.append(AlertEvent(
                    kind: .lowQuota(remainingGB: quota.remainingGB, remainingPercent: pctInt),
                    title: L10n.t("\(subName) Low Data Quota", "\(subName) 剩余流量不足提醒"),
                    body: L10n.t(
                        String(format: "Only %.1f GB (%d%%) remaining, below your alert threshold.", quota.remainingGB, pctInt),
                        String(format: "当前仅剩 %.1f GB（%d%%），低于设定的安全余量线。", quota.remainingGB, pctInt)
                    ),
                    isCritical: false
                ))
            }
        }

        if status.isExpiringSoon, let days = status.daysUntilExpiry {
            if shouldFire(key: "quota|expire", now: now, cooldown: quotaCooldownSeconds) {
                let msg = days <= 0
                    ? L10n.t("\(subName) subscription has expired.", "\(subName) 订阅套餐已到期，请及时续期以免断网。")
                    : L10n.t("\(subName) expires in \(days) day(s).", "\(subName) 订阅套餐将在 \(days) 天内到期，请留意续期。")
                emittedEvents.append(AlertEvent(
                    kind: .expiringSoon(daysRemaining: days),
                    title: L10n.t("\(subName) Expiring Soon", "\(subName) 套餐即将到期提醒"),
                    body: msg,
                    isCritical: false
                ))
            }
        }

        // Dedicated Proxy cycle expiry guard (only when Dedicated Lane + Expiry Alert are enabled)
        if let staticStatus = Self.computeStaticIPStatus(settings: settings, now: now) {
            status.staticIPStatus = staticStatus
            if staticStatus.isWarningSoon {
                if shouldFire(key: "staticip|expire", now: now, cooldown: quotaCooldownSeconds) {
                    emittedEvents.append(AlertEvent(
                        kind: .staticIPExpiringSoon(daysRemaining: staticStatus.daysRemaining, expireDateText: staticStatus.cycleEndISO),
                        title: L10n.t("\(dedicatedLabel) Renewal Reminder", "\(dedicatedLabel)即将到期续费提醒"),
                        body: L10n.t(
                            "\(dedicatedLabel) expires on \(staticStatus.cycleEndISO) (\(staticStatus.daysRemaining)d left).",
                            "\(dedicatedLabel)将于 \(staticStatus.cycleEndISO) 到期（还剩 \(staticStatus.daysRemaining) 天），请及时续费。"
                        ),
                        isCritical: false
                    ))
                }
            } else if staticStatus.isExpired && !staticStatus.needsAliveProbeForRollover {
                if shouldFire(key: "staticip|expire", now: now, cooldown: quotaCooldownSeconds) {
                    emittedEvents.append(AlertEvent(
                        kind: .staticIPExpired(expireDateText: staticStatus.cycleEndISO),
                        title: L10n.t("\(dedicatedLabel) Cycle Expired", "\(dedicatedLabel)已到期提醒"),
                        body: L10n.t(
                            "\(dedicatedLabel) reached its \(settings.staticIPCycleDays)-day cycle on \(staticStatus.cycleEndISO).",
                            "\(dedicatedLabel)（\(staticStatus.cycleEndISO)）已满 \(settings.staticIPCycleDays) 天周期，请确认是否已续费。"
                        ),
                        isCritical: false
                    ))
                }
            }
        }

        return status
    }

    private mutating func shouldFire(key: String, now: Date, cooldown: TimeInterval) -> Bool {
        if cooldownUntilByKey.count > 64 {
            cooldownUntilByKey = cooldownUntilByKey.filter { $0.value > now }
        }
        if let until = cooldownUntilByKey[key], now < until {
            return false
        }
        cooldownUntilByKey[key] = now.addingTimeInterval(cooldown)
        return true
    }
}
