import Foundation
import AppKit

// MARK: - Native App Icon Resolver (Cached in Memory, Zero Repeated Disk I/O)

@MainActor
final class AppIconCache {
    static let shared = AppIconCache()
    private var cache: [String: NSImage] = [:]

    func icon(forProcessPath processPath: String, appName: String) -> NSImage? {
        let key = appBundlePath(from: processPath) ?? appName
        if let hit = cache[key] { return hit }

        if let bundlePath = appBundlePath(from: processPath),
           FileManager.default.fileExists(atPath: bundlePath) {
            let img = NSWorkspace.shared.icon(forFile: bundlePath)
            img.size = NSSize(width: 20, height: 20)
            cache[key] = img
            return img
        }
        return nil
    }

    func fallbackSymbol(for appName: String, isDedicatedListener: Bool = false) -> String {
        if isDedicatedListener { return "lock.shield.fill" }
        let lower = appName.lowercased()
        if lower.contains("emulator") || lower.contains("模拟器") { return "iphone.gen3" }
        if lower.contains("cursor") || lower.contains("vs code") || lower.contains("xcode") { return "chevron.left.forwardslash.chevron.right" }
        if lower.contains("claude") || lower.contains("gemini") || lower.contains("chatgpt") { return "sparkles" }
        if lower.contains("spotify") || lower.contains("music") { return "music.note" }
        if lower.contains("slack") || lower.contains("discord") || lower.contains("telegram") || lower.contains("wechat") || lower.contains("lark") { return "bubble.left.and.bubble.right.fill" }
        if ["curl", "git", "node", "python3", "python", "codex", "ssh", "docker", "go", "cargo", "npm", "pnpm"].contains(lower) {
            return "terminal.fill"
        }
        if lower.contains("macos") || lower.contains("system") || lower.contains("系统服务") {
            return "gearshape.fill"
        }
        return "app.dashed"
    }

    private func appBundlePath(from path: String) -> String? {
        guard !path.isEmpty, let range = path.range(of: ".app/", options: .caseInsensitive) else {
            if path.lowercased().hasSuffix(".app") { return path }
            return nil
        }
        let endIdx = path.index(range.lowerBound, offsetBy: 4)
        return String(path[..<endIdx])
    }
}

// MARK: - Traffic Display Models

struct ConnectionDomainDetail: Identifiable, Hashable, Sendable {
    let id: String
    let host: String
    let ruleSummary: String
    let activeCount: Int
    let recentCount: Int
    let totalBytes: Int64
}

struct LaneGroupItem: Identifiable, Sendable {
    let id: String
    let lane: RouteLane
    let appName: String
    let rawProcess: String
    let sampleProcessPath: String
    let inboundName: String
    let primaryDomain: String
    let domains: [ConnectionDomainDetail]
    let activeCount: Int
    let recentCount: Int
    let totalBytes: Int64
    let lastSeen: Date
    let tag: String
    let isShortLivedOnly: Bool
    let isLeak: Bool
    let isFallback: Bool
    let isCurrentApp: Bool
    let isDedicatedListener: Bool
    let isTunBypassed: Bool
    let matchedRuleHint: String
    let exitNode: String
    var spikeBytesInWindow: Int64 = 0
}

struct TrackedConnection: Sendable {
    let id: String
    var lane: RouteLane
    var isRejected: Bool
    var appName: String
    var rawProcess: String
    var processPath: String
    var host: String
    var rule: String
    var rulePayload: String
    var inboundName: String
    var exitNode: String
    var isFallback: Bool
    var isLeak: Bool
    var upload: Int64
    var download: Int64
    var isActive: Bool
    var lastSeen: Date
}

// MARK: - Pure Classification & Frozen Row Order Engines (Unit-Tested)

enum ConnectionClassifier {
    static func isInnerRelay(_ connection: MihomoConnection) -> Bool {
        (connection.metadata.type ?? "").caseInsensitiveCompare("Inner") == .orderedSame
    }

    static func classifyLane(
        chains: [String],
        inboundName: String,
        dedicatedProxyNames: Set<String>,
        dedicatedListenerNames: Set<String>,
        dedicatedEnabled: Bool = true
    ) -> RouteLane {
        if dedicatedEnabled && (!dedicatedProxyNames.isEmpty || !dedicatedListenerNames.isEmpty) {
            if dedicatedListenerNames.contains(inboundName)
                || chains.contains(where: { dedicatedProxyNames.contains($0) }) {
                return .dedicated
            }
        }
        if chains.contains(where: { $0.uppercased() == "DIRECT" }) {
            return .direct
        }
        return .proxy
    }

    static func isHighRiskTarget(
        host: String,
        processPath: String,
        rawProcess: String,
        keywords: [String] = HUDSettings.defaultHighRiskKeywords
    ) -> Bool {
        AlertGuardEngine.isHighRiskTarget(
            host: host,
            processPath: processPath,
            rawProcess: rawProcess,
            keywords: keywords
        )
    }

    static func normalizeAppName(
        process: String,
        processPath: String,
        inboundName: String,
        dedicatedListeners: [DedicatedListenerInfo] = []
    ) -> String {
        if !inboundName.isEmpty,
           let matched = dedicatedListeners.first(where: { $0.name == inboundName }) {
            return "\(matched.name) · \(matched.port)"
        }
        let p = process.lowercased()
        let path = processPath.lowercased()
        if p.contains("chrome") || path.contains("google chrome.app") { return "Chrome" }
        if p.contains("safari") || path.contains("/safari.app/") { return "Safari" }
        if p.contains("arc") && path.contains("/arc.app/") { return "Arc" }
        if p.contains("firefox") || path.contains("/firefox.app/") { return "Firefox" }
        if p.contains("edge") && path.contains("microsoft edge.app") { return "Edge" }
        if p.contains("chatgpt") || path.contains("/chatgpt.app/") { return "ChatGPT" }
        if p.contains("claude") && path.contains("/claude.app/") { return "Claude" }
        if p.contains("gemini") && path.contains("/gemini.app/") { return "Gemini" }
        if p.contains("cursor") || path.contains("/cursor.app/") { return "Cursor" }
        if p.contains("code") && path.contains("visual studio code") { return "VS Code" }
        if p == "studio" || path.contains("android studio.app") { return "Android Studio" }
        if p.contains("qemu-system") { return "Android Emulator" }
        if p.contains("wechat") { return "WeChat" }
        if p.contains("feishu") || p.contains("lark") { return "Lark / Feishu" }
        if p.contains("slack") && path.contains("/slack.app/") { return "Slack" }
        if p.contains("discord") { return "Discord" }
        if p.contains("telegram") { return "Telegram" }
        if p.contains("spotify") { return "Spotify" }
        if p.contains("neteasemusic") { return "NetEase Music" }
        if p == "apsd" || p == "trustd" || p == "cloudd" || p == "nsurlsessiond" { return "macOS System" }
        if !process.isEmpty { return process }
        if !processPath.isEmpty { return URL(fileURLWithPath: processPath).lastPathComponent }
        return "System / Inbound"
    }

    static func rootDomain(_ host: String) -> String {
        let clean = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.allSatisfy({ $0.isNumber || $0 == "." || $0 == ":" }) { return clean }
        let parts = clean.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return clean }
        let suffix2 = parts.suffix(2).joined(separator: ".")
        if ["co.jp", "com.cn", "org.cn", "net.cn", "co.uk"].contains(suffix2) && parts.count >= 3 {
            return parts.suffix(3).joined(separator: ".")
        }
        return suffix2
    }
}

/// Freezes row order while drawer is open so numbers update in-place without visual jumping.
struct LaneOrderStabilizer: Sendable {
    private var frozenItemRank: [String: Int] = [:]
    private var frozenDomainRank: [String: [String: Int]] = [:]
    private var nextFrozenItemRank: Int = 0

    mutating func reset() {
        frozenItemRank.removeAll()
        frozenDomainRank.removeAll()
        nextFrozenItemRank = 0
    }

    static func initialCompare(_ a: LaneGroupItem, _ b: LaneGroupItem) -> Bool {
        if a.isLeak != b.isLeak { return a.isLeak }
        if a.isCurrentApp != b.isCurrentApp { return a.isCurrentApp }
        if (a.activeCount > 0) != (b.activeCount > 0) { return a.activeCount > 0 }
        if a.activeCount != b.activeCount { return a.activeCount > b.activeCount }
        if a.totalBytes != b.totalBytes { return a.totalBytes > b.totalBytes }
        return a.appName < b.appName
    }

    mutating func sortItems(_ items: [LaneGroupItem], freezeOrder: Bool) -> [LaneGroupItem] {
        guard freezeOrder else {
            return items.sorted(by: Self.initialCompare)
        }
        if frozenItemRank.isEmpty {
            let sorted = items.sorted(by: Self.initialCompare)
            for item in sorted {
                frozenItemRank[item.id] = nextFrozenItemRank
                nextFrozenItemRank += 1
            }
            return sorted
        }
        let newcomers = items.filter { frozenItemRank[$0.id] == nil }.sorted(by: Self.initialCompare)
        for item in newcomers {
            frozenItemRank[item.id] = nextFrozenItemRank
            nextFrozenItemRank += 1
        }
        return items.sorted { a, b in
            if a.isLeak != b.isLeak { return a.isLeak }
            return (frozenItemRank[a.id] ?? Int.max) < (frozenItemRank[b.id] ?? Int.max)
        }
    }

    mutating func sortDomains(
        _ rawDomains: [ConnectionDomainDetail],
        bucketKey: String,
        freezeOrder: Bool
    ) -> [ConnectionDomainDetail] {
        if freezeOrder, var existingMap = frozenDomainRank[bucketKey], !existingMap.isEmpty {
            var nextIdx = (existingMap.values.max() ?? -1) + 1
            let sortedNew = rawDomains
                .filter { existingMap[$0.host] == nil }
                .sorted { ($0.activeCount, $0.totalBytes, $0.host) > ($1.activeCount, $1.totalBytes, $1.host) }
            for d in sortedNew {
                existingMap[d.host] = nextIdx
                nextIdx += 1
            }
            frozenDomainRank[bucketKey] = existingMap
            return rawDomains.sorted { (existingMap[$0.host] ?? Int.max) < (existingMap[$1.host] ?? Int.max) }
        }

        let sorted = rawDomains.sorted {
            if $0.activeCount != $1.activeCount { return $0.activeCount > $1.activeCount }
            if $0.totalBytes != $1.totalBytes { return $0.totalBytes > $1.totalBytes }
            return $0.host < $1.host
        }
        if freezeOrder {
            var map: [String: Int] = [:]
            for (idx, d) in sorted.enumerated() { map[d.host] = idx }
            frozenDomainRank[bucketKey] = map
        }
        return sorted
    }
}

// MARK: - Live Traffic Monitor Store

struct ActionFeedbackToast: Equatable, Sendable {
    let message: String
    let isError: Bool
    let showUndo: Bool
}

struct RecentAutoHealRecord: Equatable, Sendable {
    let targetLabel: String
    let ruleID: String
    let mutationGeneration: Int
    let healedAt: Date
}

@MainActor
final class TrafficMonitorStore: ObservableObject {
    @Published var isDemoMode: Bool = false
    @Published var isConnected: Bool = false
    @Published var quota: QuotaInfo = QuotaInfo()
    @Published var uploadSpeedBps: Double = 0
    @Published var downloadSpeedBps: Double = 0
    @Published var dedicatedItems: [LaneGroupItem] = []
    @Published var proxyItems: [LaneGroupItem] = []
    @Published var directItems: [LaneGroupItem] = []
    @Published var rejectedCount: Int = 0
    @Published var innerFilteredCount: Int = 0
    @Published var clashBaseRules: [UnifiedRuleItem] = []
    @Published var managedOverrides: [RuleOverride] = []
    @Published var bypassSummary: BypassSummary = BypassSummary()
    @Published var activeLeakItem: LaneGroupItem? = nil
    @Published var isRefreshingQuota: Bool = false
    @Published var lastPollError: String? = nil
    @Published var recentFrontmostAppName: String = ""

    // Stage A: Real Hot-Reroute & Mount State
    @Published var mountStatus: RuleMountStatus = .notMounted
    @Published var isMountedScriptOutdated: Bool = false
    @Published var activeScriptIsGlobalFallback: Bool = false
    @Published var loopbackListening: Bool = false
    @Published var loopbackError: String? = nil
    @Published var isApplyingRuleChange: Bool = false
    @Published var canUndo: Bool = false
    @Published var latestUndoDescription: String? = nil
    @Published var feedbackToast: ActionFeedbackToast? = nil

    // Stage B: Node Quick-Switch, Delay Test, Triple Alert Guard, Route Simulator & Settings
    @Published var settings: HUDSettings = HUDSettings()
    @Published var launchAtLoginStatus: LaunchAtLoginStatus = .disabled
    @Published var quotaGuardStatus: QuotaGuardStatus = QuotaGuardStatus()
    @Published var spikingAppBytes: [String: Int64] = [:]
    @Published var proxyNodes: [ProxyNodeItem] = []
    @Published var availableRegions: [ProxyRegion] = []
    @Published var availableSelectorGroups: [String] = []
    @Published var availableDedicatedProxyCandidates: [String] = []
    @Published var mainSelectorGroupName: String = ""
    @Published var isSwitchingProxyNode: Bool = false
    @Published var switchingNodeName: String? = nil
    @Published var isBatchTestingDelays: Bool = false
    @Published var isAutoSelectingFastestNode: Bool = false
    @Published var isStaticIPUnhealthy: Bool = false
    @Published var staticIPLatencyMs: Int? = nil
    @Published var isProbingStaticIPHealth: Bool = false
    @Published var directLatencyMs: Int? = nil
    @Published var isDirectUnreachable: Bool = false
    @Published var isProbingDirectLatency: Bool = false
    @Published var isExitIPDrifted: Bool = false
    @Published var detectedDedicatedExitIP: String? = nil
    @Published var lastExitIPProbeDate: Date? = nil
    @Published var isProbingExitIP: Bool = false
    @Published var exitIPProbeError: String? = nil
    @Published var isGuardDegraded: Bool = false
    @Published var persistentAutoHealFailureLabel: String? = nil
    @Published var recentAutoHeal: RecentAutoHealRecord? = nil
    @Published private(set) var cachedRulesVersion: Int = 0

    var onAlertTriggered: ((String, String, Bool) -> Void)?

    var dedicatedLaneDisplayName: String {
        let trimmed = settings.dedicatedLaneLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? RouteLane.dedicated.title : trimmed
    }

    var proxyLaneShortName: String {
        let cleaned = quota.profileName
            .replacingOccurrences(of: "_VPN", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return RouteLane.proxy.shortLabel }
        return cleaned.count <= 14 ? cleaned : RouteLane.proxy.shortLabel
    }

    var primaryDedicatedProxyName: String? {
        if let firstConfigured = settings.dedicatedProxyNames.first(where: { !$0.isEmpty }) {
            return firstConfigured
        }
        return effectiveDedicatedProxyNames.sorted().first
    }

    var effectiveDedicatedProxyNames: Set<String> {
        guard settings.enableDedicatedLane else { return [] }
        let explicit = Set(settings.dedicatedProxyNames.filter { !$0.isEmpty })
        if !explicit.isEmpty { return explicit }
        return Set(discoveredCustomProxyNames)
    }

    var totalRulesCount: Int {
        managedOverrides.count + clashBaseRules.count
    }

    var hasAmberWarning: Bool {
        quotaGuardStatus.hasWarning || !spikingAppBytes.isEmpty
    }

    var currentHandleAlertMode: HandleAlertMode {
        HandleAlertMode.resolve(
            hasActiveLeak: activeLeakItem != nil,
            hasPersistentAutoHealFailure: persistentAutoHealFailureLabel != nil,
            isExitIPDrifted: settings.enableDedicatedLane && settings.enableExitIPDriftCheck && isExitIPDrifted,
            isGuardDegraded: isGuardDegraded,
            isStaticIPUnhealthy: settings.enableDedicatedLane && isStaticIPUnhealthy,
            hasAmberWarning: hasAmberWarning
        )
    }

    var autoDetectedExitProbeProxy: String? {
        let dedicated = effectiveDedicatedProxyNames
        if let matched = bypassSummary.dedicatedListeners.first(where: { dedicated.contains($0.proxy) }) {
            return "http://127.0.0.1:\(matched.port)"
        }
        if let first = bypassSummary.dedicatedListeners.first {
            return "http://127.0.0.1:\(first.port)"
        }
        return nil
    }

    var effectiveExitProbeProxy: String {
        let manual = settings.dedicatedExitProbeProxy.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty { return manual }
        return autoDetectedExitProbeProxy ?? ""
    }

    var guardDegradedSummaryText: String? {
        guard isGuardDegraded else { return nil }
        if !isConnected {
            return L10n.t("Clash core offline — AI leak guard inactive", "Clash 内核已断连，高危走偏守卫暂停")
        }
        if mountStatus == .mountedPendingReload {
            return L10n.t("Reload profile in Clash Verge to activate guard", "脚本已挂载，需在 Clash Verge 刷新配置激活守卫")
        }
        return L10n.t("Hot-reroute unmounted — auto-pullback disabled", "一键改分流规则集未挂载，自动拉回已失效")
    }

    nonisolated static func computeGuardDegraded(
        enableDedicatedLane: Bool,
        enableHighRiskGuard: Bool,
        isConnected: Bool,
        mountStatus: RuleMountStatus,
        hasCompletedInitialCheck: Bool
    ) -> Bool {
        guard enableDedicatedLane && enableHighRiskGuard else { return false }
        guard hasCompletedInitialCheck else { return false }
        return !isConnected || mountStatus != .ready
    }

    var activeSpikeBanner: (appName: String, bytes: Int64)? {
        guard let top = spikingAppBytes.max(by: { $0.value < $1.value }) else { return nil }
        return (top.key, top.value)
    }

    var activeQuotaWarningText: String? {
        if settings.enableDedicatedLane, let staticStatus = quotaGuardStatus.staticIPStatus {
            if staticStatus.isExpired {
                return L10n.t(
                    "\(dedicatedLaneDisplayName) expired (\(staticStatus.endDateShortText)) · Renew",
                    "\(dedicatedLaneDisplayName)已到期（\(staticStatus.endDateShortText)），请确认续费"
                )
            }
            if staticStatus.isWarningSoon {
                return L10n.t(
                    "\(dedicatedLaneDisplayName): \(staticStatus.daysRemaining)d left (\(staticStatus.endDateShortText))",
                    "\(dedicatedLaneDisplayName)还剩 \(staticStatus.daysRemaining) 天到期（\(staticStatus.endDateShortText)）· 请续费"
                )
            }
        }
        if quotaGuardStatus.isLowQuota {
            let pct = Int(round(quota.remainingRatio * 100))
            return L10n.t(
                String(format: "Low quota: %.1f GB (%d%%) left", quota.remainingGB, pct),
                String(format: "余量偏低：仅剩 %.1f GB (%d%%)", quota.remainingGB, pct)
            )
        }
        if quotaGuardStatus.isExpiringSoon, let days = quotaGuardStatus.daysUntilExpiry {
            return days <= 0
                ? L10n.t("Subscription expired", "套餐已到期，请及时续期")
                : L10n.t("Expires in \(days) day(s)", "套餐将于 \(days) 天内到期")
        }
        return nil
    }

    var currentActiveNodeDelayMs: Int? {
        guard let d = nodeDelayCache[quota.activeNode], d > 0 else { return nil }
        return d
    }

    private let mihomoClient: MihomoClient
    private let configReader: ClashConfigReader
    private let loopbackServer: LoopbackRuleServer
    private let ruleManager: RuleOverrideManager
    private let settingsStore: HUDSettingsStore
    private var alertEngine: AlertGuardEngine

    private var timer: Timer?
    private var isDrawerVisible: Bool = false
    private var configReloadCounter: Int = 0
    private var tracked: [String: TrackedConnection] = [:]
    private var lastDownloadTotal: Int64? = nil
    private var lastUploadTotal: Int64? = nil
    private var lastPollDate: Date? = nil
    private var discoveredCustomProxyNames: [String] = []
    private var dedicatedListenerNames: Set<String> = []
    private var activeScriptPath: String? = nil
    private var stabilizer = LaneOrderStabilizer()

    private struct SimulationCacheEntry {
        let host: String
        let rulesVersion: Int
        let activeNode: String
        let mainSelectorGroupName: String
        let mountStatus: RuleMountStatus
        let result: RouteSimulationResult?
    }

    private var cachedProxiesMap: [String: MihomoProxyEntry] = [:]
    private var cachedMihomoRules: [MihomoRuleEntry] = []
    private var lastRulesFetchDate: Date? = nil
    private var isFetchingRules: Bool = false
    private var nodeDelayCache: [String: Int] = [:]
    private var nodeHistoryTimeCache: [String: String] = [:]
    private var testingNodeNames: Set<String> = []
    private var lastSimulationCache: SimulationCacheEntry? = nil
    private var isProbingStaticIPRollover: Bool = false
    private var lastStaticIPRolloverProbeDate: Date = .distantPast
    private var lastStaticIPDeadAlertDate: Date = .distantPast
    private var staticIPHealthTracker = StaticIPHealthTracker()
    private var staticIPHealthProbeGen: Int = 0
    private var lastStaticIPHealthProbeDate: Date = .distantPast
    private var nextStaticIPHealthRetryDate: Date? = nil
    private var directLatencyProbeGen: Int = 0
    private var lastDirectLatencyProbeDate: Date = .distantPast
    private var suppressHealthProbeUntil: Date = .distantPast
    private var isPollingInFlight: Bool = false
    private var hasCheckedInitialMountStatus: Bool = false
    private var ruleMutationGeneration: Int = 0
    private var autoPullbackTracker = AutoPullbackRetryTracker()
    private var inFlightAutoPullbackIDs: Set<String> = []
    private var leakingSubdomainsByParent: [String: Set<String>] = [:]
    private var inFlightStrictKillIDs: Set<String> = []
    private var lastStrictKillToastDate: Date = .distantPast
    private var exitIPProbeGen: Int = 0
    private var lastExitIPProbeAttemptDate: Date = .distantPast
    private var lastExitIPDriftAlertKey: String = ""
    private var lastExitIPDriftAlertDate: Date = .distantPast

    private let historyTTL: TimeInterval = 600
    private let splitByDomainApps: Set<String> = [
        "Chrome", "Safari", "Arc", "Firefox", "Edge", "Android Emulator",
        "node", "python3", "python", "curl", "java", "go"
    ]

    private final class WeakStoreRef: @unchecked Sendable {
        weak var value: TrafficMonitorStore?
        init(_ value: TrafficMonitorStore) { self.value = value }
    }

    private final class NoOpMihomoRuleAPI: MihomoRuleAPI, Sendable {
        func fetchRuleProviders() -> Result<[String: MihomoRuleProvider], MihomoClientError> { .success([:]) }
        func reloadRuleProvider(name: String) -> Result<Void, MihomoClientError> { .success(()) }
        func closeConnection(id: String) -> Result<Void, MihomoClientError> { .success(()) }
    }

    init(
        mihomoClient: MihomoClient = MihomoClient(),
        configReader: ClashConfigReader = ClashConfigReader(),
        loopbackServer: LoopbackRuleServer = LoopbackRuleServer(),
        settingsStore: HUDSettingsStore = HUDSettingsStore(),
        demoOptions: DemoLaunchOptions = .disabled
    ) {
        self.mihomoClient = mihomoClient
        self.configReader = configReader
        self.loopbackServer = loopbackServer
        self.settingsStore = settingsStore

        if demoOptions.enabled {
            let demoDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("cvh-demo-ephemeral-\(UUID().uuidString)", isDirectory: true)
            self.ruleManager = RuleOverrideManager(
                appSupportDir: demoDir,
                loopbackServer: loopbackServer,
                mihomoAPI: NoOpMihomoRuleAPI()
            )
            self.isDemoMode = true
            let demoSettings = DemoDataProvider.makeSettings(options: demoOptions)
            self.settings = demoSettings
            L10n.language = demoSettings.appLanguage
            self.alertEngine = AlertGuardEngine(settings: demoSettings)
            self.launchAtLoginStatus = .enabled
            self.applyDemoSnapshot(threeLane: demoOptions.threeLaneMode)
            return
        }

        self.ruleManager = RuleOverrideManager(loopbackServer: loopbackServer, mihomoAPI: mihomoClient)

        let loadedSettings = settingsStore.load()
        self.settings = loadedSettings
        L10n.language = loadedSettings.appLanguage
        self.mihomoClient.setCustomSocketPath(loadedSettings.customSocketPath)
        self.alertEngine = AlertGuardEngine(settings: loadedSettings)
        self.launchAtLoginStatus = LaunchAtLoginManager.currentStatus()

        self.managedOverrides = ruleManager.overrides
        self.canUndo = ruleManager.canUndo
        self.latestUndoDescription = ruleManager.latestUndoDescription

        loadLocalConfigMetadata()
        if let legacyAlias = RuleOverrideManager.extractLegacyProxyAliasPath(fromScriptAt: self.activeScriptPath) {
            loopbackServer.setLegacyProxyAliasPath(legacyAlias)
        }

        loopbackServer.onStateChanged = { [weak self] listening, err in
            Task { @MainActor in
                self?.loopbackListening = listening
                self?.loopbackError = err
            }
        }
        loopbackServer.start()

        refreshMountStatusAsync()
        startPolling()
    }

    private func applyDemoSnapshot(threeLane: Bool) {
        self.isConnected = true
        self.mountStatus = .ready
        self.loopbackListening = true
        self.quota = DemoDataProvider.makeQuota()
        self.uploadSpeedBps = 188_416
        self.downloadSpeedBps = 4_404_019
        self.mainSelectorGroupName = "Proxy"
        self.availableSelectorGroups = ["Proxy", "Streaming", "AI Services"]
        self.availableDedicatedProxyCandidates = ["Residential-JP", "Static-US", "🇯🇵 Tokyo IEPL-01"]
        self.discoveredCustomProxyNames = ["Residential-JP"]
        let (nodes, delays) = DemoDataProvider.makeProxyNodes()
        self.proxyNodes = nodes
        self.nodeDelayCache = delays
        self.availableRegions = ProxyNodeSorter.availableRegions(from: nodes.map(\.name))
        self.cachedProxiesMap = DemoDataProvider.makeDemoProxiesMap()
        self.cachedMihomoRules = DemoDataProvider.makeDemoMihomoRules()
        self.staticIPLatencyMs = threeLane ? 62 : nil
        self.directLatencyMs = 18
        self.rejectedCount = 14
        self.innerFilteredCount = 3
        self.managedOverrides = DemoDataProvider.makeManagedOverrides(threeLane: threeLane)
        self.clashBaseRules = [
            UnifiedRuleItem(id: "demo-1", pattern: "openai.com", lane: threeLane ? .dedicated : .proxy, source: L10n.t("Clash Custom Rule · DOMAIN-SUFFIX", "Clash 自定义规则 · DOMAIN-SUFFIX")),
            UnifiedRuleItem(id: "demo-2", pattern: "github.com", lane: .proxy, source: L10n.t("Clash Custom Rule · DOMAIN-SUFFIX", "Clash 自定义规则 · DOMAIN-SUFFIX")),
            UnifiedRuleItem(id: "demo-3", pattern: "RFC1918 LAN", lane: .direct, source: "TUN route-exclude-address")
        ]
        var demoBypass = BypassSummary()
        demoBypass.tunExcludedCIDRs = ["RFC1918 LAN"]
        demoBypass.tunExcludedRawCIDRs = ["192.168.0.0/16", "10.0.0.0/8"]
        demoBypass.systemBypassDomains = ["localhost", "127.0.0.1", "*.local"]
        self.bypassSummary = demoBypass
        let lanes = DemoDataProvider.makeLaneItems(threeLane: threeLane)
        self.dedicatedItems = lanes.dedicated
        self.proxyItems = lanes.proxy
        self.directItems = lanes.direct
        let (qStatus, _) = alertEngine.evaluateQuotaOnly(self.quota, now: Date())
        self.quotaGuardStatus = qStatus
        self.cachedRulesVersion &+= 1
    }

    func shutdown() {
        timer?.invalidate()
        timer = nil
        loopbackServer.stop()
    }

    func handleSystemWake() {
        suppressHealthProbeUntil = Date().addingTimeInterval(25)
        nextStaticIPHealthRetryDate = nil
        staticIPHealthTracker.clearFailureStreak()
        staticIPHealthProbeGen &+= 1
        directLatencyProbeGen &+= 1
        exitIPProbeGen &+= 1
        loopbackServer.ensureListening()
        refreshMountStatusAsync()
        pollOnce(forceUIRebuild: true)
    }

    func startPolling() {
        scheduleTimer(interval: isDrawerVisible ? 1.2 : 5.0)
        pollOnce(forceUIRebuild: true)
    }

    func setDrawerVisible(_ visible: Bool, previousFrontmostApp: String? = nil) {
        guard !isDemoMode else { return }
        if let app = previousFrontmostApp, !app.isEmpty {
            recentFrontmostAppName = app
        }
        if !visible {
            stabilizer.reset()
        }
        guard isDrawerVisible != visible else {
            if visible { rebuildPublishedLanes() }
            return
        }
        isDrawerVisible = visible
        if visible {
            stabilizer.reset()
        }
        scheduleTimer(interval: visible ? 1.2 : 5.0)
        if visible {
            refreshLaunchAtLoginStatus()
            pollOnce(forceUIRebuild: true)
            refreshMountStatusAsync()
            refreshMihomoRulesIfNeeded(force: false)
        }
    }

    private func scheduleTimer(interval: TimeInterval) {
        timer?.invalidate()
        let nextTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollOnce(forceUIRebuild: false)
            }
        }
        nextTimer.tolerance = isDrawerVisible ? 0.15 : 0.8
        timer = nextTimer
    }

    func refreshQuotaFromSubscriptionHeader() {
        if isDemoMode {
            quota.lastSyncDate = Date()
            quota.syncSourceLabel = L10n.t("Demo", "演示数据")
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Demo mode: simulated quota refresh (zero network access).", "演示模式：已模拟刷新余量（零网络请求）。"),
                isError: false,
                showUndo: false
            )
            return
        }
        guard !isRefreshingQuota else { return }
        loadLocalConfigMetadata()
        guard let urlStr = quota.subscriptionURL else { return }
        isRefreshingQuota = true

        ClashConfigReader.fetchSubscriptionUserInfo(urlString: urlStr) { [weak self] info in
            Task { @MainActor in
                guard let self else { return }
                self.isRefreshingQuota = false
                if let info {
                    if let up = info.uploadBytes { self.quota.uploadBytes = up }
                    if let down = info.downloadBytes { self.quota.downloadBytes = down }
                    self.quota.totalBytes = info.totalBytes
                    if let exp = info.expireDate { self.quota.expireDate = exp }
                    self.quota.lastSyncDate = Date()
                    self.quota.syncSourceLabel = L10n.t("Verified", "刚刚精确对账")
                    self.evaluateQuotaOnlyNow()
                } else {
                    self.loadLocalConfigMetadata()
                }
            }
        }
    }

    // MARK: - Stage A Real Hot-Reroute & Script Mount Actions

    private func recomputeMountedScriptOutdated() {
        guard !isDemoMode, mountStatus != .notMounted else {
            if isMountedScriptOutdated { isMountedScriptOutdated = false }
            return
        }
        let groupHint = settings.mainSelectorGroupOverride
        let dedicatedProxy = primaryDedicatedProxyName ?? ""
        let outdated = RuleOverrideManager.mountedScriptNeedsUpdate(
            scriptPath: activeScriptPath,
            mainGroupHint: groupHint,
            dedicatedProxyName: dedicatedProxy,
            blockDedicatedUDP: settings.dedicatedBlockUDP,
            enableDedicatedLane: settings.enableDedicatedLane
        )
        if isMountedScriptOutdated != outdated {
            isMountedScriptOutdated = outdated
        }
    }

    private func recomputeGuardDegradedState() {
        let degraded = Self.computeGuardDegraded(
            enableDedicatedLane: settings.enableDedicatedLane,
            enableHighRiskGuard: settings.enableHighRiskGuard,
            isConnected: isConnected,
            mountStatus: mountStatus,
            hasCompletedInitialCheck: hasCheckedInitialMountStatus
        )
        if isGuardDegraded != degraded {
            isGuardDegraded = degraded
        }
    }

    func refreshMountStatusAsync() {
        guard !isDemoMode else { return }
        let scriptPath = self.activeScriptPath
        let manager = self.ruleManager
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let status = manager.checkMountStatus(scriptPath: scriptPath)
            Task { @MainActor in
                guard let self else { return }
                self.hasCheckedInitialMountStatus = true
                if self.mountStatus != status {
                    self.mountStatus = status
                }
                self.recomputeGuardDegradedState()
                self.recomputeMountedScriptOutdated()
            }
        }
    }

    func enableOneClickReroute() {
        if isDemoMode {
            mountStatus = .ready
            isMountedScriptOutdated = false
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Demo mode: simulated script mount (no files modified).", "演示模式：已模拟挂载脚本（未修改任何本地文件）。"),
                isError: false,
                showUndo: false
            )
            return
        }
        guard !isApplyingRuleChange else { return }
        loadLocalConfigMetadata()
        guard let scriptPath = activeScriptPath else {
            feedbackToast = ActionFeedbackToast(
                message: RerouteError.scriptPathNotFound.localizedDescription,
                isError: true,
                showUndo: false
            )
            return
        }

        let groupHint = settings.mainSelectorGroupOverride.isEmpty ? mainSelectorGroupName : settings.mainSelectorGroupOverride
        let dedicatedProxy = settings.enableDedicatedLane ? (primaryDedicatedProxyName ?? "") : ""
        let blockUDP = settings.enableDedicatedLane && settings.dedicatedBlockUDP

        isApplyingRuleChange = true
        let manager = self.ruleManager
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = manager.mountEnhanceScript(
                scriptPath: scriptPath,
                mainGroupHint: groupHint,
                dedicatedProxyName: dedicatedProxy,
                blockDedicatedUDP: blockUDP
            )
            let nextStatus = manager.checkMountStatus(scriptPath: scriptPath)
            Task { @MainActor in
                guard let self else { return }
                self.isApplyingRuleChange = false
                self.mountStatus = nextStatus
                self.hasCheckedInitialMountStatus = true
                self.recomputeGuardDegradedState()
                self.recomputeMountedScriptOutdated()
                switch result {
                case .success(let backupURL):
                    let name = backupURL.lastPathComponent
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t(
                            "Backed up (\(name)) & mounted! Reload your profile once in Clash Verge to activate.",
                            "已备份原脚本（\(name)）并完成挂载！请去 Clash Verge 点一下当前配置的「刷新 / 重载」即可激活。"
                        ),
                        isError: false,
                        showUndo: false
                    )
                case .failure(let err):
                    self.feedbackToast = ActionFeedbackToast(
                        message: err.localizedDescription,
                        isError: true,
                        showUndo: false
                    )
                }
            }
        }
    }

    func restoreOriginalClashScript() {
        if isDemoMode {
            mountStatus = .notMounted
            isMountedScriptOutdated = false
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Demo mode: simulated script restore (no files modified).", "演示模式：已模拟还原脚本（未修改任何本地文件）。"),
                isError: false,
                showUndo: false
            )
            return
        }
        guard !isApplyingRuleChange else { return }
        loadLocalConfigMetadata()
        guard let scriptPath = activeScriptPath else {
            feedbackToast = ActionFeedbackToast(
                message: RerouteError.scriptPathNotFound.localizedDescription,
                isError: true,
                showUndo: false
            )
            return
        }

        isApplyingRuleChange = true
        let manager = self.ruleManager
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = manager.restoreOriginalScript(scriptPath: scriptPath)
            let nextStatus = manager.checkMountStatus(scriptPath: scriptPath)
            Task { @MainActor in
                guard let self else { return }
                self.isApplyingRuleChange = false
                self.mountStatus = nextStatus
                self.hasCheckedInitialMountStatus = true
                self.recomputeGuardDegradedState()
                self.recomputeMountedScriptOutdated()
                switch result {
                case .success(let msg):
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t(
                            "\(msg). Reload profile in Clash Verge to finish restoring.",
                            "\(msg)。在 Clash Verge 刷新配置后将完全恢复未挂载前状态。"
                        ),
                        isError: false,
                        showUndo: false
                    )
                case .failure(let err):
                    self.feedbackToast = ActionFeedbackToast(
                        message: err.localizedDescription,
                        isError: true,
                        showUndo: false
                    )
                }
            }
        }
    }

    func rerouteBoundaryMessage(for item: LaneGroupItem) -> String? {
        if item.isDedicatedListener {
            return L10n.t(
                "Routed via local dedicated listener (\(item.inboundName)), bypassing rule engine.",
                "该连接通过本地专属监听端口（\(item.inboundName)）直达出口，绕过了分流规则引擎，不能仅靠改规则切走。"
            )
        }
        if item.isTunBypassed {
            return L10n.t(
                "Excluded from TUN routing (always DIRECT); bypasses Clash rules.",
                "该地址在 TUN 路由排除名单内（始终直连），不经过分流规则引擎。"
            )
        }
        return nil
    }

    func recommendedLeakRerouteScope(for item: LaneGroupItem) -> RerouteScope {
        let matchedByProcess = AlertGuardEngine.isHighRiskTarget(
            host: "",
            processPath: item.sampleProcessPath,
            rawProcess: item.rawProcess,
            keywords: settings.highRiskKeywords
        )
        return matchedByProcess ? .app : .domain
    }

    func laneDisplayName(_ lane: RouteLane) -> String {
        switch lane {
        case .dedicated: return dedicatedLaneDisplayName
        case .proxy: return proxyLaneShortName
        case .direct: return RouteLane.direct.title
        }
    }

    func applyReroute(item: LaneGroupItem, targetLane: RouteLane, scope: RerouteScope, customHost: String? = nil) {
        if isDemoMode {
            let targetHost = (customHost?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? customHost!
                : item.primaryDomain
            if case .success(let candidate) = RuleOverrideManager.buildRuleOverride(
                scope: scope,
                host: targetHost,
                rawProcess: item.rawProcess,
                processPath: item.sampleProcessPath,
                appDisplayName: item.appName,
                targetLane: targetLane
            ) {
                let (next, _, _) = RuleOverrideManager.upsert(candidate, into: managedOverrides)
                managedOverrides = next
                cachedRulesVersion &+= 1
                feedbackToast = ActionFeedbackToast(
                    message: L10n.t(
                        "Demo mode: routed \(candidate.displayLabel) → \(laneDisplayName(targetLane)) (in-memory only).",
                        "演示模式：已模拟将「\(candidate.displayLabel)」切至\(laneDisplayName(targetLane))（仅内存演示）。"
                    ),
                    isError: false,
                    showUndo: false
                )
            }
            return
        }
        guard !isApplyingRuleChange else { return }

        let targetHost = (customHost?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? customHost!
            : item.primaryDomain

        if item.isDedicatedListener {
            feedbackToast = ActionFeedbackToast(
                message: RerouteError.dedicatedListenerUnsupported(item.inboundName).localizedDescription,
                isError: true,
                showUndo: false
            )
            return
        }
        if item.isTunBypassed || ClashConfigReader.isIPv4(targetHost, containedInAnyCIDR: bypassSummary.tunExcludedRawCIDRs) {
            feedbackToast = ActionFeedbackToast(
                message: RerouteError.tunBypassUnsupported(targetHost).localizedDescription,
                isError: true,
                showUndo: false
            )
            return
        }
        guard mountStatus == .ready else {
            feedbackToast = ActionFeedbackToast(
                message: RerouteError.providersNotReady.localizedDescription,
                isError: true,
                showUndo: false
            )
            return
        }

        let built = RuleOverrideManager.buildRuleOverride(
            scope: scope,
            host: targetHost,
            rawProcess: item.rawProcess,
            processPath: item.sampleProcessPath,
            appDisplayName: item.appName,
            targetLane: targetLane
        )
        guard case .success(let candidate) = built else {
            if case .failure(let err) = built {
                feedbackToast = ActionFeedbackToast(message: err.localizedDescription, isError: true, showUndo: false)
            }
            return
        }

        let connIDs = matchingActiveConnectionIDs(for: [candidate])
        let label = laneDisplayName(targetLane)
        let blockUDP = settings.dedicatedBlockUDP
        isApplyingRuleChange = true
        let manager = self.ruleManager

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = manager.applyReroute(
                override: candidate,
                matchingConnectionIDs: connIDs,
                laneLabel: label,
                blockDedicatedUDP: blockUDP
            )
            Task { @MainActor in
                guard let self else { return }
                self.isApplyingRuleChange = false
                self.syncOverrideStateFromManager()
                switch result {
                case .success(let summary):
                    let connText = summary.closedConnections > 0
                        ? L10n.t(", closed \(summary.closedConnections) old conn(s)", "，已断开 \(summary.closedConnections) 条旧连接")
                        : ""
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t(
                            "\(summary.description) (\(summary.elapsedMs)ms verified\(connText))",
                            "\(summary.description)（\(summary.elapsedMs)ms 核验生效\(connText)）"
                        ),
                        isError: false,
                        showUndo: self.canUndo
                    )
                    if candidate.lane == .dedicated {
                        self.clearResolvedLeaks(coveredBy: [candidate])
                    }
                    self.refreshMihomoRulesIfNeeded(force: true)
                    self.pollOnce(forceUIRebuild: true)
                case .failure(let err):
                    self.feedbackToast = ActionFeedbackToast(
                        message: err.localizedDescription,
                        isError: true,
                        showUndo: false
                    )
                    self.refreshMountStatusAsync()
                }
            }
        }
    }

    func deleteManagedOverride(_ override: RuleOverride) {
        if isDemoMode {
            managedOverrides.removeAll { $0.id == override.id }
            cachedRulesVersion &+= 1
            feedbackToast = ActionFeedbackToast(
                message: L10n.t(
                    "Demo mode: removed rule for \(override.displayLabel) (in-memory only).",
                    "演示模式：已模拟删除「\(override.displayLabel)」规则（仅内存演示）。"
                ),
                isError: false,
                showUndo: false
            )
            return
        }
        guard !isApplyingRuleChange else { return }
        let connIDs = matchingActiveConnectionIDs(for: [override])
        let label = laneDisplayName(override.lane)
        isApplyingRuleChange = true
        let manager = self.ruleManager

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = manager.deleteOverride(id: override.id, matchingConnectionIDs: connIDs, laneLabel: label)
            Task { @MainActor in
                guard let self else { return }
                self.isApplyingRuleChange = false
                self.syncOverrideStateFromManager()
                switch result {
                case .success(let summary):
                    let connText = summary.closedConnections > 0
                        ? L10n.t(", closed \(summary.closedConnections) old conn(s)", "，已断开 \(summary.closedConnections) 条旧连接")
                        : ""
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t(
                            "\(summary.description) (\(summary.elapsedMs)ms\(connText))",
                            "\(summary.description)（\(summary.elapsedMs)ms 生效\(connText)）"
                        ),
                        isError: false,
                        showUndo: self.canUndo
                    )
                    self.refreshMihomoRulesIfNeeded(force: true)
                    self.pollOnce(forceUIRebuild: true)
                case .failure(let err):
                    self.feedbackToast = ActionFeedbackToast(
                        message: err.localizedDescription,
                        isError: true,
                        showUndo: false
                    )
                }
            }
        }
    }

    func undoLastRuleAction() {
        if isDemoMode {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Demo mode: undo is simulated in live mode.", "演示模式：撤销操作仅在真实连接模式生效。"),
                isError: false,
                showUndo: false
            )
            return
        }
        guard !isApplyingRuleChange, canUndo else { return }
        let trackedSnapshot = Array(tracked.values)
        isApplyingRuleChange = true
        let manager = self.ruleManager

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = manager.undoLastAction { targets in
                Self.matchingActiveConnectionIDs(in: trackedSnapshot, for: targets)
            }
            Task { @MainActor in
                guard let self else { return }
                self.isApplyingRuleChange = false
                self.syncOverrideStateFromManager()
                switch result {
                case .success(let summary):
                    let connText = summary.closedConnections > 0
                        ? L10n.t(", closed \(summary.closedConnections) old conn(s)", "，已断开 \(summary.closedConnections) 条旧连接")
                        : ""
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t(
                            "\(summary.description) (\(summary.elapsedMs)ms\(connText))",
                            "\(summary.description)（\(summary.elapsedMs)ms 生效\(connText)）"
                        ),
                        isError: false,
                        showUndo: self.canUndo
                    )
                    self.refreshMihomoRulesIfNeeded(force: true)
                    self.pollOnce(forceUIRebuild: true)
                case .failure(let err):
                    self.feedbackToast = ActionFeedbackToast(
                        message: err.localizedDescription,
                        isError: true,
                        showUndo: false
                    )
                }
            }
        }
    }

    private func syncOverrideStateFromManager(isFromAutoHeal: Bool = false) {
        self.managedOverrides = ruleManager.overrides
        self.canUndo = ruleManager.canUndo
        self.latestUndoDescription = ruleManager.latestUndoDescription
        self.ruleMutationGeneration &+= 1
        if !isFromAutoHeal {
            self.recentAutoHeal = nil
        }
        self.cachedRulesVersion &+= 1
    }

    // MARK: - Stage B: Proxy Node Quick-Switch & Latency Testing

    private func updateProxyInventory(from proxies: [String: MihomoProxyEntry]) {
        self.cachedProxiesMap = proxies

        let selectors = proxies
            .filter { ($0.value.type ?? "") == "Selector" && $0.key.uppercased() != "GLOBAL" }
            .map(\.key)
            .sorted()
        if self.availableSelectorGroups != selectors {
            self.availableSelectorGroups = selectors
        }

        // Build selectable dedicated proxy candidates (custom proxies + concrete leaf proxies)
        let groupTypes: Set<String> = ["Selector", "URLTest", "Fallback", "LoadBalance", "Relay", "Direct", "Reject", "RejectDrop", "Pass", "Compatible"]
        var dedicatedCandidates = discoveredCustomProxyNames
        for (name, entry) in proxies.sorted(by: { $0.key < $1.key }) {
            let t = entry.type ?? ""
            if !groupTypes.contains(t) && !ProxyNodeSorter.isInfoOrMetaNode(name) && !dedicatedCandidates.contains(name) {
                dedicatedCandidates.append(name)
            }
        }
        if self.availableDedicatedProxyCandidates != dedicatedCandidates {
            self.availableDedicatedProxyCandidates = dedicatedCandidates
        }

        let selectorKey: String
        if !settings.mainSelectorGroupOverride.isEmpty, proxies[settings.mainSelectorGroupOverride] != nil {
            selectorKey = settings.mainSelectorGroupOverride
            mainSelectorGroupName = selectorKey
        } else if !mainSelectorGroupName.isEmpty, proxies[mainSelectorGroupName] != nil {
            selectorKey = mainSelectorGroupName
        } else if let preferred = selectors.first(where: { ClashConfigReader.isPreferredSelectorGroupName($0) }) {
            selectorKey = preferred
            mainSelectorGroupName = selectorKey
        } else if let fallbackKey = selectors.first {
            selectorKey = fallbackKey
            mainSelectorGroupName = selectorKey
        } else {
            return
        }

        guard let group = proxies[selectorKey] else { return }
        if let mainNow = group.now, !mainNow.isEmpty, quota.activeNode != mainNow {
            quota.activeNode = mainNow
        }

        let validProxyNames = Set(proxies.keys)
        for key in nodeDelayCache.keys where !validProxyNames.contains(key) {
            nodeDelayCache.removeValue(forKey: key)
        }
        for key in nodeHistoryTimeCache.keys where !validProxyNames.contains(key) {
            nodeHistoryTimeCache.removeValue(forKey: key)
        }

        for (name, entry) in proxies {
            guard !testingNodeNames.contains(name) else { continue }
            if let latest = entry.history?.last {
                if let time = latest.time, !time.isEmpty {
                    if nodeHistoryTimeCache[name] != time {
                        nodeHistoryTimeCache[name] = time
                        if let delay = latest.delay, delay > 0 {
                            nodeDelayCache[name] = delay
                        } else if latest.delay == 0 {
                            nodeDelayCache[name] = -1
                        }
                    }
                } else if nodeDelayCache[name] == nil, let historical = entry.latestValidDelayMs {
                    nodeDelayCache[name] = historical
                }
            }
        }

        let groupAll = group.all ?? []
        let regions = ProxyNodeSorter.availableRegions(from: groupAll)
        if self.availableRegions != regions {
            self.availableRegions = regions
        }

        rebuildProxyNodesList(candidates: groupAll, proxies: proxies)
    }

    private func rebuildProxyNodesList(candidates: [String]? = nil, proxies: [String: MihomoProxyEntry]? = nil) {
        let map = proxies ?? cachedProxiesMap
        let rawList = candidates ?? (map[mainSelectorGroupName]?.all ?? proxyNodes.map(\.name))
        let preferredRegion = ProxyRegion(rawValue: settings.preferredRegionFilter)
        let sortedNames = ProxyNodeSorter.sortCandidateNames(
            rawList,
            currentNode: quota.activeNode,
            preferredRegion: preferredRegion
        )

        let nextItems: [ProxyNodeItem] = sortedNames.map { name in
            let entry = map[name]
            return ProxyNodeItem(
                name: name,
                type: entry?.type ?? "",
                isCurrent: name == quota.activeNode,
                region: ProxyNodeSorter.detectRegion(name),
                isFree: ProxyNodeSorter.isFreeNode(name),
                delayMs: nodeDelayCache[name],
                isTesting: testingNodeNames.contains(name)
            )
        }
        if self.proxyNodes != nextItems {
            self.proxyNodes = nextItems
        }
    }

    func selectProxyNode(_ nodeName: String) {
        if isDemoMode {
            quota.activeNode = nodeName
            proxyNodes = proxyNodes.map { n in
                var copy = n
                copy.isCurrent = (n.name == nodeName)
                return copy
            }
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Switched node to \(nodeName)", "已切换代理节点至「\(nodeName)」"),
                isError: false,
                showUndo: false
            )
            return
        }
        guard !isSwitchingProxyNode, !isAutoSelectingFastestNode else { return }
        guard nodeName != quota.activeNode else { return }

        let groupName = mainSelectorGroupName
        let client = mihomoClient
        isSwitchingProxyNode = true
        switchingNodeName = nodeName

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let putRes = client.selectProxy(group: groupName, nodeName: nodeName)
            let verifyRes = client.fetchProxiesResult()

            Task { @MainActor in
                guard let self else { return }
                self.isSwitchingProxyNode = false
                self.switchingNodeName = nil

                switch putRes {
                case .failure(let err):
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t("Failed switching node: \(err.localizedDescription)", "切换节点失败：\(err.localizedDescription)"),
                        isError: true,
                        showUndo: false
                    )
                case .success:
                    switch verifyRes {
                    case .success(let verifiedMap):
                        let actualNow = verifiedMap[groupName]?.now ?? ""
                        guard actualNow == nodeName else {
                            self.feedbackToast = ActionFeedbackToast(
                                message: L10n.t("Core did not switch to \(nodeName) (still \(actualNow))", "内核未能切到「\(nodeName)」（当前仍为 \(actualNow)）"),
                                isError: true,
                                showUndo: false
                            )
                            self.updateProxyInventory(from: verifiedMap)
                            return
                        }
                        self.quota.activeNode = nodeName
                        self.updateProxyInventory(from: verifiedMap)
                        self.cachedRulesVersion &+= 1
                        self.feedbackToast = ActionFeedbackToast(
                            message: L10n.t("Switched to \(nodeName) (synced with Clash Verge)", "已切换代理节点至「\(nodeName)」（Clash Verge 已实时同步）"),
                            isError: false,
                            showUndo: false
                        )
                    case .failure(let verifyErr):
                        self.feedbackToast = ActionFeedbackToast(
                            message: L10n.t("Switch sent, but verification failed: \(verifyErr.localizedDescription)", "节点切换请求已发送，但二次核验失败：\(verifyErr.localizedDescription)"),
                            isError: true,
                            showUndo: false
                        )
                    }
                    self.pollOnce(forceUIRebuild: true)
                }
            }
        }
    }

    var canUndoRecentAutoHeal: Bool {
        guard let heal = recentAutoHeal else { return false }
        return !isApplyingRuleChange && canUndo && heal.mutationGeneration == ruleMutationGeneration
    }

    func dismissRecentAutoHeal() {
        recentAutoHeal = nil
    }

    func undoRecentAutoHeal() {
        guard let heal = recentAutoHeal,
              !isApplyingRuleChange,
              canUndo,
              heal.mutationGeneration == ruleMutationGeneration else {
            recentAutoHeal = nil
            return
        }
        undoLastRuleAction()
    }

    func launchClashVergeApp() {
        if isDemoMode {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Demo mode: Clash Verge launch is disabled.", "演示模式：不会启动本机 Clash Verge。"),
                isError: false,
                showUndo: false
            )
            return
        }
        let appURL = URL(fileURLWithPath: "/Applications/Clash Verge.app")
        guard FileManager.default.fileExists(atPath: appURL.path) else {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Clash Verge.app not found in /Applications", "未在 /Applications 中找到 Clash Verge.app"),
                isError: true,
                showUndo: false
            )
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { [weak self] _, err in
            Task { @MainActor in
                guard let self else { return }
                if let err {
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t("Failed launching Clash Verge: \(err.localizedDescription)", "启动 Clash Verge 失败：\(err.localizedDescription)"),
                        isError: true,
                        showUndo: false
                    )
                } else {
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t("Launching Clash Verge, reconnecting…", "正在拉起 Clash Verge，稍候自动重连…"),
                        isError: false,
                        showUndo: false
                    )
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                        self?.pollOnce(forceUIRebuild: true)
                    }
                }
            }
        }
    }

    func switchToFastestNode(region: ProxyRegion? = nil) {
        if isDemoMode {
            let targetRegion = region ?? ProxyRegion(rawValue: settings.preferredRegionFilter)
            let pool = proxyNodes.filter { targetRegion == nil || $0.region == targetRegion }
            if let best = pool.filter({ ($0.delayMs ?? 9999) > 0 }).min(by: { ($0.delayMs ?? 9999) < ($1.delayMs ?? 9999) }) {
                selectProxyNode(best.name)
            }
            return
        }
        guard !isSwitchingProxyNode, !isAutoSelectingFastestNode else { return }
        isAutoSelectingFastestNode = true

        let targetRegion = region ?? ProxyRegion(rawValue: settings.preferredRegionFilter)
        let groupName = mainSelectorGroupName
        let client = mihomoClient
        let currentKnownNodes = proxyNodes.map(\.name)
        let initialActiveNode = quota.activeNode

        let storeRef = WeakStoreRef(self)
        DispatchQueue.global(qos: .userInitiated).async {
            var candidatePool = currentKnownNodes
            if candidatePool.isEmpty, case .success(let fetchedMap) = client.fetchProxiesResult() {
                candidatePool = fetchedMap[groupName]?.all ?? []
            }
            let targets = ProxyNodeSorter.eligibleFastestCandidates(from: candidatePool, region: targetRegion)
            guard !targets.isEmpty else {
                Task { @MainActor in
                    guard let self = storeRef.value else { return }
                    self.isAutoSelectingFastestNode = false
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t("No eligible proxy nodes found", "当前订阅里未找到可用的代理节点"),
                        isError: true,
                        showUndo: false
                    )
                }
                return
            }

            final class DelayAccumulator: @unchecked Sendable {
                private let lock = NSLock()
                private var values: [String: Int] = [:]
                func set(_ node: String, _ delay: Int) {
                    lock.lock()
                    values[node] = delay
                    lock.unlock()
                }
                func snapshot() -> [String: Int] {
                    lock.lock()
                    defer { lock.unlock() }
                    return values
                }
            }
            let accumulator = DelayAccumulator()
            let semaphore = DispatchSemaphore(value: 6)
            let group = DispatchGroup()

            for node in targets {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    semaphore.wait()
                    let res = client.testProxyDelay(nodeName: node, timeoutMs: 3200)
                    semaphore.signal()
                    switch res {
                    case .success(let ms) where ms > 0:
                        accumulator.set(node, ms)
                    default:
                        accumulator.set(node, -1)
                    }
                    group.leave()
                }
            }

            group.wait()
            let snapshotDelays = accumulator.snapshot()
            let best = snapshotDelays
                .filter { $0.value > 0 }
                .min { lhs, rhs in
                    if lhs.value != rhs.value { return lhs.value < rhs.value }
                    return lhs.key < rhs.key
                }

            guard let best else {
                Task { @MainActor in
                    guard let self = storeRef.value else { return }
                    self.isAutoSelectingFastestNode = false
                    for (node, ms) in snapshotDelays {
                        self.nodeDelayCache[node] = ms
                    }
                    self.rebuildProxyNodesList()
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t("All candidate nodes timed out", "候选节点测速全部超时，请检查本地网络"),
                        isError: true,
                        showUndo: false
                    )
                }
                return
            }

            if best.key == initialActiveNode {
                Task { @MainActor in
                    guard let self = storeRef.value else { return }
                    for (node, ms) in snapshotDelays {
                        self.nodeDelayCache[node] = ms
                    }
                    self.rebuildProxyNodesList()
                    self.isAutoSelectingFastestNode = false
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t("\(best.key) is already fastest (\(best.value) ms)", "当前节点「\(best.key)」已是最快（\(best.value) ms）"),
                        isError: false,
                        showUndo: false
                    )
                    if self.isStaticIPUnhealthy {
                        self.recheckStaticIPHealthNow()
                    }
                }
                return
            }

            Task { @MainActor in
                guard let self = storeRef.value else { return }
                for (node, ms) in snapshotDelays {
                    self.nodeDelayCache[node] = ms
                }
                self.rebuildProxyNodesList()
            }

            let putRes = client.selectProxy(group: groupName, nodeName: best.key)
            let verifyRes = client.fetchProxiesResult()

            Task { @MainActor in
                guard let self = storeRef.value else { return }
                self.isAutoSelectingFastestNode = false
                switch putRes {
                case .failure(let err):
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t("Auto-switch fastest node failed: \(err.localizedDescription)", "自动切至最快节点失败：\(err.localizedDescription)"),
                        isError: true,
                        showUndo: false
                    )
                case .success:
                    switch verifyRes {
                    case .success(let verifiedMap) where verifiedMap[groupName]?.now == best.key:
                        self.quota.activeNode = best.key
                        self.updateProxyInventory(from: verifiedMap)
                        self.cachedRulesVersion &+= 1
                        self.feedbackToast = ActionFeedbackToast(
                            message: L10n.t("Switched to fastest node: \(best.key) (\(best.value) ms)", "已一键切至最快节点「\(best.key)」（\(best.value) ms）"),
                            isError: false,
                            showUndo: false
                        )
                        self.pollOnce(forceUIRebuild: true)
                        if self.settings.enableDedicatedLane && self.settings.enableStaticIPHealthCheck {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                                guard let self, self.isConnected, self.settings.enableDedicatedLane, self.settings.enableStaticIPHealthCheck else { return }
                                self.recheckStaticIPHealthNow()
                            }
                        }
                    default:
                        self.feedbackToast = ActionFeedbackToast(
                            message: L10n.t("Switch request sent for \(best.key); verifying core state.", "已发送切换至「\(best.key)」，请稍候确认内核状态"),
                            isError: true,
                            showUndo: false
                        )
                    }
                }
            }
        }
    }

    func recheckStaticIPHealthNow() {
        if isDemoMode {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Demo mode: dedicated exit healthy (62ms, simulated).", "演示模式：专属出口健康（62ms，仅内存演示）。"),
                isError: false,
                showUndo: false
            )
            return
        }
        guard isConnected, settings.enableDedicatedLane, primaryDedicatedProxyName != nil else { return }
        runStaticIPHealthProbe(now: Date(), force: true)
    }

    private func resetStaticIPHealthState() {
        staticIPHealthProbeGen &+= 1
        staticIPHealthTracker.reset()
        nextStaticIPHealthRetryDate = nil
        if isStaticIPUnhealthy { isStaticIPUnhealthy = false }
        if staticIPLatencyMs != nil { staticIPLatencyMs = nil }
    }

    func probeDirectLatencyNow() {
        if isDemoMode {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Demo mode: simulated direct latency check.", "演示模式：已模拟直连测速（零网络请求）。"),
                isError: false,
                showUndo: false
            )
            return
        }
        guard isConnected else { return }
        runDirectLatencyProbe(now: Date())
    }

    private func checkDirectLatencyIfNeeded(at now: Date) {
        guard isConnected, now >= suppressHealthProbeUntil else { return }
        let interval: TimeInterval = isDrawerVisible ? 60 : 180
        guard now.timeIntervalSince(lastDirectLatencyProbeDate) >= interval else { return }
        runDirectLatencyProbe(now: now)
    }

    private func runDirectLatencyProbe(now: Date) {
        guard !isProbingDirectLatency, isConnected else { return }
        isProbingDirectLatency = true
        lastDirectLatencyProbeDate = now
        let gen = directLatencyProbeGen
        let client = mihomoClient

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let res = client.testProxyDelay(
                nodeName: "DIRECT",
                testURL: "http://connect.rom.miui.com/generate_204",
                timeoutMs: 3000
            )
            let isTransportError: Bool
            let delay: Int?
            switch res {
            case .success(let ms) where ms > 0:
                delay = ms
                isTransportError = false
            case .failure(.transport):
                delay = nil
                isTransportError = true
            default:
                delay = nil
                isTransportError = false
            }
            Task { @MainActor in
                guard let self else { return }
                self.isProbingDirectLatency = false
                guard self.directLatencyProbeGen == gen,
                      self.isConnected,
                      !isTransportError else {
                    return
                }
                if let delay {
                    if self.directLatencyMs != delay { self.directLatencyMs = delay }
                    if self.isDirectUnreachable { self.isDirectUnreachable = false }
                } else {
                    if self.directLatencyMs != nil { self.directLatencyMs = nil }
                    if !self.isDirectUnreachable { self.isDirectUnreachable = true }
                }
            }
        }
    }

    private func checkStaticIPHealthIfNeeded(at now: Date) {
        guard settings.enableDedicatedLane, settings.enableStaticIPHealthCheck, primaryDedicatedProxyName != nil else {
            if isStaticIPUnhealthy || staticIPLatencyMs != nil || staticIPHealthTracker.consecutiveFailures > 0 {
                resetStaticIPHealthState()
            }
            return
        }
        guard isConnected, now >= suppressHealthProbeUntil else { return }
        if let retryAt = nextStaticIPHealthRetryDate, now >= retryAt {
            nextStaticIPHealthRetryDate = nil
            runStaticIPHealthProbe(now: now, force: true)
            return
        }
        let interval: TimeInterval = isStaticIPUnhealthy ? 60 : 180
        guard now.timeIntervalSince(lastStaticIPHealthProbeDate) >= interval else { return }
        runStaticIPHealthProbe(now: now, force: false)
    }

    private func runStaticIPHealthProbe(now: Date, force: Bool) {
        guard !isProbingStaticIPHealth, isConnected else { return }
        guard settings.enableDedicatedLane, let targetProxy = primaryDedicatedProxyName else { return }
        if !force && !settings.enableStaticIPHealthCheck { return }

        isProbingStaticIPHealth = true
        lastStaticIPHealthProbeDate = now
        let gen = staticIPHealthProbeGen
        let laneTitle = dedicatedLaneDisplayName
        let client = mihomoClient

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let res = client.testProxyDelay(nodeName: targetProxy, timeoutMs: 4000)
            let isTransportError: Bool
            let delay: Int?
            switch res {
            case .success(let ms) where ms > 0:
                delay = ms
                isTransportError = false
            case .failure(.transport):
                delay = nil
                isTransportError = true
            default:
                delay = nil
                isTransportError = false
            }
            Task { @MainActor in
                guard let self else { return }
                self.isProbingStaticIPHealth = false
                guard self.staticIPHealthProbeGen == gen,
                      self.isConnected,
                      !isTransportError,
                      self.settings.enableDedicatedLane,
                      (force || self.settings.enableStaticIPHealthCheck) else {
                    return
                }
                let outcome = self.staticIPHealthTracker.recordProbe(delayMs: delay, now: Date())
                if self.isStaticIPUnhealthy != outcome.isUnhealthy {
                    self.isStaticIPUnhealthy = outcome.isUnhealthy
                }
                if self.staticIPLatencyMs != outcome.latestLatencyMs {
                    self.staticIPLatencyMs = outcome.latestLatencyMs
                }
                if outcome.shouldRetrySoon {
                    self.nextStaticIPHealthRetryDate = Date().addingTimeInterval(10)
                } else {
                    self.nextStaticIPHealthRetryDate = nil
                }
                if outcome.shouldNotifyOutage {
                    self.onAlertTriggered?(
                        L10n.t("\(laneTitle) Unreachable", "\(laneTitle)连通异常"),
                        L10n.t(
                            "\(targetProxy) timed out twice in a row. Try switching relay node or check your dedicated proxy.",
                            "连续 2 次检测 \(targetProxy) 超时不可达，建议切最快中转节点或检查专属代理。"
                        ),
                        true
                    )
                }
            }
        }
    }

    func testSingleNodeDelay(_ nodeName: String) {
        if isDemoMode {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Demo mode: simulated latency check for \(nodeName).", "演示模式：已模拟测速「\(nodeName)」。"),
                isError: false,
                showUndo: false
            )
            return
        }
        runDelayTests(for: [nodeName], isBatch: false)
    }

    func testRecommendedNodeDelays(region: ProxyRegion? = nil) {
        if isDemoMode {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Demo mode: simulated concurrent node benchmark.", "演示模式：已模拟并发节点测速（零网络请求）。"),
                isError: false,
                showUndo: false
            )
            return
        }
        guard !isBatchTestingDelays else { return }
        let targets: [String]
        if let region {
            targets = proxyNodes.filter { $0.region == region || $0.isCurrent }.map(\.name)
        } else {
            var merged = proxyNodes.filter { !$0.isFree }.prefix(16).map(\.name)
            if !quota.activeNode.isEmpty, !merged.contains(quota.activeNode), proxyNodes.contains(where: { $0.name == quota.activeNode }) {
                merged.insert(quota.activeNode, at: 0)
            }
            targets = Array(merged)
        }
        guard !targets.isEmpty else { return }
        runDelayTests(for: targets, isBatch: true)
    }

    private func runDelayTests(for nodeNames: [String], isBatch: Bool) {
        let uniqueNames = nodeNames.filter { !testingNodeNames.contains($0) }
        guard !uniqueNames.isEmpty else { return }

        for name in uniqueNames {
            testingNodeNames.insert(name)
        }
        if isBatch {
            isBatchTestingDelays = true
        }
        rebuildProxyNodesList()

        let client = mihomoClient
        let storeRef = WeakStoreRef(self)
        DispatchQueue.global(qos: .userInitiated).async {
            let semaphore = DispatchSemaphore(value: 6)
            let group = DispatchGroup()

            for node in uniqueNames {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    semaphore.wait()
                    let res = client.testProxyDelay(nodeName: node, timeoutMs: 3800)
                    semaphore.signal()

                    let delayVal: Int
                    switch res {
                    case .success(let ms): delayVal = ms
                    case .failure: delayVal = -1
                    }

                    Task { @MainActor in
                        guard let self = storeRef.value else { return }
                        self.nodeDelayCache[node] = delayVal
                        self.testingNodeNames.remove(node)
                        self.rebuildProxyNodesList()
                    }
                    group.leave()
                }
            }

            group.notify(queue: .main) {
                Task { @MainActor in
                    guard let self = storeRef.value else { return }
                    if isBatch {
                        self.isBatchTestingDelays = false
                    }
                }
            }
        }
    }

    // MARK: - Stage B: Route Simulator & Direct Preset Rule

    func refreshMihomoRulesIfNeeded(force: Bool) {
        guard !isFetchingRules else { return }
        if !force,
           !cachedMihomoRules.isEmpty,
           let last = lastRulesFetchDate,
           Date().timeIntervalSince(last) < 45 {
            return
        }
        isFetchingRules = true
        let client = mihomoClient

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fetched = client.fetchRules()
            Task { @MainActor in
                guard let self else { return }
                self.isFetchingRules = false
                if let fetched, !fetched.isEmpty {
                    self.cachedMihomoRules = fetched
                    self.lastRulesFetchDate = Date()
                    self.cachedRulesVersion &+= 1
                }
            }
        }
    }

    func simulateRoute(for rawQuery: String) -> RouteSimulationResult? {
        guard let host = RouteSimulator.extractQueryableHost(from: rawQuery) else { return nil }
        if let cached = lastSimulationCache,
           cached.host == host,
           cached.rulesVersion == cachedRulesVersion,
           cached.activeNode == quota.activeNode,
           cached.mainSelectorGroupName == mainSelectorGroupName,
           cached.mountStatus == mountStatus {
            return cached.result
        }
        let result = RouteSimulator.simulate(
            rawQuery: host,
            managedOverrides: managedOverrides,
            mountStatus: mountStatus,
            mihomoRules: cachedMihomoRules,
            proxies: cachedProxiesMap,
            dedicatedProxyNames: effectiveDedicatedProxyNames,
            primaryDedicatedProxy: primaryDedicatedProxyName,
            blockDedicatedUDP: settings.dedicatedBlockUDP,
            bypassSummary: bypassSummary,
            activeNode: quota.activeNode,
            mainSelectorGroupName: mainSelectorGroupName
        )
        lastSimulationCache = SimulationCacheEntry(
            host: host,
            rulesVersion: cachedRulesVersion,
            activeNode: quota.activeNode,
            mainSelectorGroupName: mainSelectorGroupName,
            mountStatus: mountStatus,
            result: result
        )
        return result
    }

    func applySimulatedDomainRule(host: String, targetLane: RouteLane) {
        if isDemoMode {
            if case .success(let candidate) = RuleOverrideManager.buildRuleOverride(
                scope: .domain,
                host: host,
                rawProcess: "",
                processPath: "",
                appDisplayName: host,
                targetLane: targetLane
            ) {
                let (next, _, _) = RuleOverrideManager.upsert(candidate, into: managedOverrides)
                managedOverrides = next
                cachedRulesVersion &+= 1
                feedbackToast = ActionFeedbackToast(
                    message: L10n.t(
                        "Demo mode: preset \(host) → \(laneDisplayName(targetLane)) (in-memory only).",
                        "演示模式：已模拟预设「\(host)」→ \(laneDisplayName(targetLane))（仅内存演示）。"
                    ),
                    isError: false,
                    showUndo: false
                )
            }
            return
        }
        guard !isApplyingRuleChange else { return }
        if RouteSimulator.isLoopbackHost(host) {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Loopback (\(host)) always goes DIRECT.", "本机回环地址（\(host)）始终直连，不经过 Clash 分流规则引擎。"),
                isError: true,
                showUndo: false
            )
            return
        }
        if ClashConfigReader.isIPv4(host, containedInAnyCIDR: bypassSummary.tunExcludedRawCIDRs) {
            feedbackToast = ActionFeedbackToast(
                message: RerouteError.tunBypassUnsupported(host).localizedDescription,
                isError: true,
                showUndo: false
            )
            return
        }
        guard mountStatus == .ready else {
            feedbackToast = ActionFeedbackToast(
                message: RerouteError.providersNotReady.localizedDescription,
                isError: true,
                showUndo: false
            )
            return
        }

        let built = RuleOverrideManager.buildRuleOverride(
            scope: .domain,
            host: host,
            rawProcess: "",
            processPath: "",
            appDisplayName: host,
            targetLane: targetLane
        )
        guard case .success(let candidate) = built else {
            if case .failure(let err) = built {
                feedbackToast = ActionFeedbackToast(message: err.localizedDescription, isError: true, showUndo: false)
            }
            return
        }

        let connIDs = matchingActiveConnectionIDs(for: [candidate])
        let label = laneDisplayName(targetLane)
        let blockUDP = settings.dedicatedBlockUDP
        isApplyingRuleChange = true
        let manager = ruleManager

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = manager.applyReroute(
                override: candidate,
                matchingConnectionIDs: connIDs,
                laneLabel: label,
                blockDedicatedUDP: blockUDP
            )
            Task { @MainActor in
                guard let self else { return }
                self.isApplyingRuleChange = false
                self.syncOverrideStateFromManager()
                switch result {
                case .success(let summary):
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t("\(summary.description) (\(summary.elapsedMs)ms verified)", "\(summary.description)（\(summary.elapsedMs)ms 核验生效）"),
                        isError: false,
                        showUndo: self.canUndo
                    )
                    if candidate.lane == .dedicated {
                        self.clearResolvedLeaks(coveredBy: [candidate])
                    }
                    self.refreshMihomoRulesIfNeeded(force: true)
                    self.pollOnce(forceUIRebuild: true)
                case .failure(let err):
                    self.feedbackToast = ActionFeedbackToast(
                        message: err.localizedDescription,
                        isError: true,
                        showUndo: false
                    )
                }
            }
        }
    }

    // MARK: - Stage B: Settings & Launch at Login Management

    @discardableResult
    func updateSettings(_ mutate: (inout HUDSettings) -> Void) -> Bool {
        var next = settings
        mutate(&next)
        guard next != settings else { return true }
        let langChanged = next.appLanguage != settings.appLanguage
        let demoDedicatedToggled = next.enableDedicatedLane != settings.enableDedicatedLane
        if isDemoMode {
            settings = next
            L10n.language = next.appLanguage
            alertEngine.updateSettings(next)
            if langChanged || demoDedicatedToggled {
                applyDemoSnapshot(threeLane: next.enableDedicatedLane)
            }
            return true
        }
        do {
            try settingsStore.save(next)
        } catch {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Failed to save settings: \(error.localizedDescription)", "保存设置失败：\(error.localizedDescription)"),
                isError: true,
                showUndo: false
            )
            return false
        }
        let socketChanged = next.customSocketPath != settings.customSocketPath
        let previousGroupOverride = settings.mainSelectorGroupOverride
        let groupChanged = next.mainSelectorGroupOverride != previousGroupOverride
        let dedicatedChanged = next.enableDedicatedLane != settings.enableDedicatedLane
            || next.dedicatedProxyNames != settings.dedicatedProxyNames
            || next.dedicatedBlockUDP != settings.dedicatedBlockUDP
        let guardPolicyChanged = next.enableDedicatedLane != settings.enableDedicatedLane
            || next.enableHighRiskGuard != settings.enableHighRiskGuard
            || next.highRiskKeywords != settings.highRiskKeywords
        let exitIPConfigChanged = next.enableDedicatedLane != settings.enableDedicatedLane
            || next.enableExitIPDriftCheck != settings.enableExitIPDriftCheck
            || next.expectedDedicatedExitIP != settings.expectedDedicatedExitIP
            || next.dedicatedExitProbeProxy != settings.dedicatedExitProbeProxy
        let regionChanged = next.preferredRegionFilter != settings.preferredRegionFilter

        settings = next
        L10n.language = next.appLanguage
        alertEngine.updateSettings(next)

        if socketChanged {
            mihomoClient.setCustomSocketPath(next.customSocketPath)
        }
        if !next.enableDedicatedLane || !next.enableStaticIPHealthCheck {
            resetStaticIPHealthState()
        }
        if guardPolicyChanged {
            autoPullbackTracker.clearAll()
            leakingSubdomainsByParent.removeAll()
            if persistentAutoHealFailureLabel != nil {
                persistentAutoHealFailureLabel = nil
            }
        }
        if exitIPConfigChanged {
            resetExitIPDriftState()
            if next.enableDedicatedLane && next.enableExitIPDriftCheck && isConnected {
                runExitIPProbe(now: Date(), force: false)
            }
        }
        if dedicatedChanged || langChanged {
            loadLocalConfigMetadata()
            cachedRulesVersion &+= 1
        }
        if groupChanged || regionChanged {
            if groupChanged && next.mainSelectorGroupOverride.isEmpty && !previousGroupOverride.isEmpty {
                self.mainSelectorGroupName = ""
            }
            if !cachedProxiesMap.isEmpty {
                updateProxyInventory(from: cachedProxiesMap)
            }
        }
        recomputeGuardDegradedState()
        recomputeMountedScriptOutdated()
        reclassifyTrackedLeaksAndAlerts()
        if socketChanged || groupChanged {
            pollOnce(forceUIRebuild: true)
        }
        return true
    }

    /// Sanitizes user-entered guard keywords so full URLs with query tokens/credentials are never persisted to settings.json.
    nonisolated static func sanitizeHighRiskKeyword(_ raw: String) -> String? {
        let trimmed = HUDSettings.normalizeKeyword(raw)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("://") || trimmed.contains("?") || trimmed.contains("#") || trimmed.contains("@") {
            return RouteSimulator.extractQueryableHost(from: trimmed)
        }
        return trimmed
    }

    @discardableResult
    func addHighRiskKeyword(_ raw: String) -> Bool {
        guard let cleaned = Self.sanitizeHighRiskKeyword(raw), !cleaned.isEmpty else {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Enter a valid domain or app name (full URLs with query tokens are not saved)", "请输入有效的域名或软件名称（不支持直接保存带参数的完整链接）"),
                isError: true,
                showUndo: false
            )
            return false
        }
        if settings.highRiskKeywords.contains(where: { HUDSettings.normalizeKeyword($0) == cleaned }) {
            return false
        }
        return updateSettings { s in
            s.highRiskKeywords.insert(cleaned, at: 0)
        }
    }

    func removeHighRiskKeyword(_ keyword: String) {
        let target = HUDSettings.normalizeKeyword(keyword)
        updateSettings { s in
            s.highRiskKeywords.removeAll { HUDSettings.normalizeKeyword($0) == target }
        }
    }

    func resetHighRiskKeywordsToDefault() {
        updateSettings { s in
            s.highRiskKeywords = HUDSettings.defaultHighRiskKeywords
        }
    }

    func resetAlertThresholdsToDefault() {
        let defaults = HUDSettings()
        updateSettings { s in
            s.enableQuotaAlert = defaults.enableQuotaAlert
            s.lowQuotaPercentThreshold = defaults.lowQuotaPercentThreshold
            s.lowQuotaGBThreshold = defaults.lowQuotaGBThreshold
            s.expiryWarningDays = defaults.expiryWarningDays
            s.enableSpikeAlert = defaults.enableSpikeAlert
            s.spikeWindowSeconds = defaults.spikeWindowSeconds
            s.spikeThresholdMB = defaults.spikeThresholdMB
        }
    }

    func renewStaticIPCycleNow() {
        let nextStart: String
        if let rolled = AlertGuardEngine.rolledOverCycleStartISO(
            currentStartISO: settings.staticIPCycleStartISO,
            cycleDays: settings.staticIPCycleDays,
            now: Date()
        ), rolled != settings.staticIPCycleStartISO {
            nextStart = rolled
        } else if let cur = AlertGuardEngine.parseISODate(settings.staticIPCycleStartISO),
                  let advanced = Calendar.current.date(byAdding: .day, value: max(1, settings.staticIPCycleDays), to: cur) {
            nextStart = AlertGuardEngine.formatISODate(advanced)
        } else {
            nextStart = AlertGuardEngine.formatISODate(Date())
        }
        if updateSettings({ $0.staticIPCycleStartISO = nextStart }) {
            let endText = quotaGuardStatus.staticIPStatus?.cycleEndISO ?? ""
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Renewed \(dedicatedLaneDisplayName) cycle (next due \(endText))", "已更新\(dedicatedLaneDisplayName)周期（下次到期 \(endText)）"),
                isError: false,
                showUndo: false
            )
        }
    }

    @discardableResult
    func updateStaticIPCycleStartISO(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return updateSettings { $0.staticIPCycleStartISO = "" }
        }
        guard let parsed = AlertGuardEngine.parseISODate(trimmed) else {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Use YYYY-MM-DD format (e.g. 2026-01-15)", "日期格式需为 YYYY-MM-DD（例如 2026-01-15）"),
                isError: true,
                showUndo: false
            )
            return false
        }
        let normalized = AlertGuardEngine.formatISODate(parsed)
        return updateSettings { $0.staticIPCycleStartISO = normalized }
    }

    private func checkAndRolloverStaticIPCycleIfNeeded(at now: Date) {
        guard isConnected,
              settings.enableDedicatedLane,
              now >= suppressHealthProbeUntil,
              let status = quotaGuardStatus.staticIPStatus,
              status.needsAliveProbeForRollover,
              let proxyToProbe = primaryDedicatedProxyName,
              !isProbingStaticIPRollover else {
            return
        }

        guard now.timeIntervalSince(lastStaticIPRolloverProbeDate) >= 300 else { return }
        isProbingStaticIPRollover = true
        lastStaticIPRolloverProbeDate = now

        let startISOAtProbe = settings.staticIPCycleStartISO
        let laneTitle = dedicatedLaneDisplayName
        let client = mihomoClient

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let res = client.testProxyDelay(nodeName: proxyToProbe, timeoutMs: 4000)
            Task { @MainActor in
                guard let self else { return }
                self.isProbingStaticIPRollover = false
                guard self.isConnected,
                      self.settings.enableDedicatedLane,
                      self.settings.enableStaticIPExpiryAlert,
                      self.settings.staticIPAutoRolloverIfAlive,
                      self.settings.staticIPCycleStartISO == startISOAtProbe else {
                    return
                }
                switch res {
                case .success(let delay) where delay > 0:
                    self.performStaticIPAutoRollover(now: Date())
                case .failure(.transport):
                    break
                default:
                    if Date().timeIntervalSince(self.lastStaticIPDeadAlertDate) >= 21_600 {
                        self.lastStaticIPDeadAlertDate = Date()
                        self.onAlertTriggered?(
                            L10n.t("\(laneTitle) Expired & Unreachable", "\(laneTitle)已到期且当前不可用"),
                            L10n.t(
                                "\(laneTitle) (\(status.cycleEndISO)) exceeded its \(self.settings.staticIPCycleDays)-day cycle and failed health probe. Please renew.",
                                "\(laneTitle)（\(status.cycleEndISO)）已超过 \(self.settings.staticIPCycleDays) 天且连通测试失败，请尽快续费。"
                            ),
                            true
                        )
                    }
                }
            }
        }
    }

    private func performStaticIPAutoRollover(now: Date) {
        guard let nextStart = AlertGuardEngine.rolledOverCycleStartISO(
            currentStartISO: settings.staticIPCycleStartISO,
            cycleDays: settings.staticIPCycleDays,
            now: now
        ), nextStart != settings.staticIPCycleStartISO else {
            return
        }
        if updateSettings({ $0.staticIPCycleStartISO = nextStart }) {
            let endText = quotaGuardStatus.staticIPStatus?.cycleEndISO ?? ""
            feedbackToast = ActionFeedbackToast(
                message: L10n.t(
                    "\(dedicatedLaneDisplayName) is still healthy; auto-rolled over to a new \(settings.staticIPCycleDays)-day cycle (next expiry \(endText)).",
                    "\(dedicatedLaneDisplayName)仍可正常使用，已自动顺延新 \(settings.staticIPCycleDays) 天周期（下次到期 \(endText)）"
                ),
                isError: false,
                showUndo: false
            )
        }
    }

    func refreshLaunchAtLoginStatus() {
        guard !isDemoMode else { return }
        let cur = LaunchAtLoginManager.currentStatus()
        if launchAtLoginStatus != cur {
            launchAtLoginStatus = cur
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        if isDemoMode {
            launchAtLoginStatus = enabled ? .enabled : .disabled
            return
        }
        switch LaunchAtLoginManager.setEnabled(enabled) {
        case .success(let status):
            launchAtLoginStatus = status
            if status == .requiresApproval {
                feedbackToast = ActionFeedbackToast(
                    message: L10n.t("Login item registered — approve in System Settings › Login Items.", "已提交登录自启请求，请在系统设置「登录项」中开启允许开关。"),
                    isError: false,
                    showUndo: false
                )
            }
        case .failure(let err):
            refreshLaunchAtLoginStatus()
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Launch at login failed (install in /Applications first): \(err.localizedDescription)", "设置登录自启失败（建议安装到 /Applications 后开启）：\(err.localizedDescription)"),
                isError: true,
                showUndo: false
            )
        }
    }

    func openSystemLoginItemsSettings() {
        LaunchAtLoginManager.openSystemLoginItemsSettings()
    }

    // MARK: - Dedicated Exit IP Drift Verification

    @discardableResult
    func updateExpectedDedicatedExitIP(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return updateSettings { $0.expectedDedicatedExitIP = "" }
        }
        guard let normalized = ExitIPDriftChecker.normalizeValidIP(trimmed) else {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Enter a valid IPv4 or IPv6 address (e.g. 203.0.113.10)", "请输入有效的 IPv4 或 IPv6 地址（例如 203.0.113.10）"),
                isError: true,
                showUndo: false
            )
            return false
        }
        return updateSettings { $0.expectedDedicatedExitIP = normalized }
    }

    @discardableResult
    func updateDedicatedExitProbeProxy(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return updateSettings { $0.dedicatedExitProbeProxy = "" }
        }
        guard let parsed = ExitIPDriftChecker.parseProxyEndpoint(trimmed) else {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Enter proxy as http://127.0.0.1:PORT or socks5://127.0.0.1:PORT", "代理格式需为 http://127.0.0.1:端口 或 socks5://127.0.0.1:端口"),
                isError: true,
                showUndo: false
            )
            return false
        }
        return updateSettings { $0.dedicatedExitProbeProxy = parsed.displayString }
    }

    func recheckExitIPNow() {
        if isDemoMode {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Demo mode: simulated exit IP verification passed.", "演示模式：已模拟出口 IP 核验通过（零网络请求）。"),
                isError: false,
                showUndo: false
            )
            return
        }
        guard settings.enableDedicatedLane else { return }
        guard ExitIPDriftChecker.normalizeValidIP(settings.expectedDedicatedExitIP) != nil else {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Set an Expected Exit IP first.", "请先填写「期望出口 IP」。"),
                isError: true,
                showUndo: false
            )
            return
        }
        guard ExitIPDriftChecker.parseProxyEndpoint(effectiveExitProbeProxy) != nil else {
            feedbackToast = ActionFeedbackToast(
                message: L10n.t("Set a valid Probe Proxy (e.g. http://127.0.0.1:PORT).", "请先填写有效的「检测代理地址」（例如 http://127.0.0.1:端口）。"),
                isError: true,
                showUndo: false
            )
            return
        }
        runExitIPProbe(now: Date(), force: true)
    }

    private func resetExitIPDriftState() {
        exitIPProbeGen &+= 1
        lastExitIPProbeAttemptDate = .distantPast
        lastExitIPDriftAlertKey = ""
        lastExitIPDriftAlertDate = .distantPast
        if isExitIPDrifted { isExitIPDrifted = false }
        if detectedDedicatedExitIP != nil { detectedDedicatedExitIP = nil }
        if exitIPProbeError != nil { exitIPProbeError = nil }
    }

    private func checkExitIPDriftIfNeeded(at now: Date) {
        guard settings.enableDedicatedLane,
              settings.enableExitIPDriftCheck,
              ExitIPDriftChecker.normalizeValidIP(settings.expectedDedicatedExitIP) != nil,
              ExitIPDriftChecker.parseProxyEndpoint(effectiveExitProbeProxy) != nil else {
            if isExitIPDrifted || exitIPProbeError != nil {
                resetExitIPDriftState()
            }
            return
        }
        guard isConnected, now >= suppressHealthProbeUntil else { return }
        let interval: TimeInterval = isExitIPDrifted ? 120 : 600
        guard now.timeIntervalSince(lastExitIPProbeAttemptDate) >= interval else { return }
        runExitIPProbe(now: now, force: false)
    }

    private func runExitIPProbe(now: Date, force: Bool) {
        guard !isProbingExitIP else { return }
        guard settings.enableDedicatedLane,
              let expectedIP = ExitIPDriftChecker.normalizeValidIP(settings.expectedDedicatedExitIP),
              let proxyEndpoint = ExitIPDriftChecker.parseProxyEndpoint(effectiveExitProbeProxy) else {
            return
        }
        if !force && !settings.enableExitIPDriftCheck { return }

        isProbingExitIP = true
        lastExitIPProbeAttemptDate = now
        let gen = exitIPProbeGen
        let laneTitle = dedicatedLaneDisplayName

        let storeRef = WeakStoreRef(self)
        Task.detached(priority: .utility) {
            let detected = await ExitIPDriftChecker.probeExitIP(proxy: proxyEndpoint, timeoutSeconds: 5.0)
            await MainActor.run {
                guard let self = storeRef.value else { return }
                self.isProbingExitIP = false
                guard self.exitIPProbeGen == gen,
                      self.settings.enableDedicatedLane,
                      (force || self.settings.enableExitIPDriftCheck) else {
                    return
                }

                let verdict = ExitIPDriftChecker.evaluate(expectedRaw: expectedIP, detectedRaw: detected)
                switch verdict {
                case .matched(let ip):
                    self.detectedDedicatedExitIP = ip
                    self.lastExitIPProbeDate = Date()
                    self.exitIPProbeError = nil
                    if self.isExitIPDrifted { self.isExitIPDrifted = false }
                    self.lastExitIPDriftAlertKey = ""
                    if force {
                        self.feedbackToast = ActionFeedbackToast(
                            message: L10n.t("Exit IP verified: \(ip)", "出口 IP 核验一致：\(ip)"),
                            isError: false,
                            showUndo: false
                        )
                    }
                case .drifted(let expected, let actual):
                    self.detectedDedicatedExitIP = actual
                    self.lastExitIPProbeDate = Date()
                    self.exitIPProbeError = nil
                    let newlyDrifted = !self.isExitIPDrifted
                    if newlyDrifted { self.isExitIPDrifted = true }
                    let alertKey = "\(expected)->\(actual)"
                    let nowDate = Date()
                    if force || alertKey != self.lastExitIPDriftAlertKey || nowDate.timeIntervalSince(self.lastExitIPDriftAlertDate) >= 1800 {
                        self.lastExitIPDriftAlertKey = alertKey
                        self.lastExitIPDriftAlertDate = nowDate
                        let killNote = self.settings.strictKillUnresolvedLeaks
                            ? L10n.t(" Dedicated connections are now being dropped until recovered.", " 已开启自动断流，恢复前会持续切断专属出口连接。")
                            : ""
                        self.onAlertTriggered?(
                            L10n.t("\(laneTitle) Exit IP Drifted!", "\(laneTitle)出口 IP 发生漂移！"),
                            L10n.t(
                                "Expected \(expected), detected \(actual). Check your dedicated proxy before using sensitive accounts.\(killNote)",
                                "期望出口 \(expected)，实测出口 \(actual)，请立即核查专属代理出口后再操作敏感账号。\(killNote)"
                            ),
                            true
                        )
                    }
                    if self.settings.strictKillUnresolvedLeaks {
                        self.pollOnce(forceUIRebuild: true)
                    }
                    if force {
                        self.feedbackToast = ActionFeedbackToast(
                            message: L10n.t("IP drift detected: got \(actual) (expected \(expected))", "检测到出口 IP 漂移：实测 \(actual)（期望 \(expected)）"),
                            isError: true,
                            showUndo: false
                        )
                    }
                case .probeFailed:
                    // Do not falsely flag drift when probe cannot connect; reachability health check handles outages.
                    self.exitIPProbeError = L10n.t("Probe unreachable (timeout)", "检测请求超时（未误报漂移）")
                    if force {
                        self.feedbackToast = ActionFeedbackToast(
                            message: L10n.t("Exit IP probe timed out via \(proxyEndpoint.displayString)", "通过 \(proxyEndpoint.displayString) 探测出口 IP 超时"),
                            isError: true,
                            showUndo: false
                        )
                    }
                case .unconfigured:
                    break
                }
            }
        }
    }

    private func evaluateQuotaOnlyNow() {
        let (status, events) = alertEngine.evaluateQuotaOnly(quota, now: Date())
        if quotaGuardStatus != status {
            quotaGuardStatus = status
        }
        for event in events {
            onAlertTriggered?(event.title, event.body, event.isCritical)
        }
    }

    private func clearResolvedLeaks(coveredBy rules: [RuleOverride]) {
        let dedicatedRules = rules.filter { $0.lane == .dedicated }
        guard !dedicatedRules.isEmpty else { return }
        for rule in dedicatedRules {
            autoPullbackTracker.clear(targetID: rule.id)
        }
        persistentAutoHealFailureLabel = autoPullbackTracker.primaryPersistentFailureLabel

        var changed = false
        for (id, var conn) in tracked where conn.isLeak {
            if dedicatedRules.contains(where: { Self.connectionMatches(conn, rule: $0) }) {
                conn.isLeak = false
                tracked[id] = conn
                changed = true
            }
        }
        if changed {
            rebuildPublishedLanes()
        }
    }

    private func clearInactiveResolvedLeaks(coveredBy rules: [RuleOverride]) {
        let dedicatedRules = rules.filter { $0.lane == .dedicated }
        guard !dedicatedRules.isEmpty else { return }
        var changed = false
        for (id, var conn) in tracked where conn.isLeak && !conn.isActive {
            if dedicatedRules.contains(where: { Self.connectionMatches(conn, rule: $0) }) {
                conn.isLeak = false
                tracked[id] = conn
                changed = true
            }
        }
        if changed {
            rebuildPublishedLanes()
        }
    }

    private func reclassifyTrackedLeaksAndAlerts() {
        let dedicatedOverrides = managedOverrides.filter { $0.lane == .dedicated }
        let guardActive = settings.enableDedicatedLane && settings.enableHighRiskGuard
        for (id, var conn) in tracked {
            let coveredByDedicatedRule = !conn.isActive
                && dedicatedOverrides.contains(where: { Self.connectionMatches(conn, rule: $0) })
            conn.isLeak = !coveredByDedicatedRule
                && guardActive
                && !conn.isRejected
                && conn.lane != .dedicated
                && AlertGuardEngine.isHighRiskTarget(
                    host: conn.host,
                    processPath: conn.processPath,
                    rawProcess: conn.rawProcess,
                    keywords: settings.highRiskKeywords
                )
            tracked[id] = conn
        }
        evaluateQuotaOnlyNow()
        rebuildPublishedLanes()
    }

    private func matchingActiveConnectionIDs(for overrides: [RuleOverride]) -> [String] {
        Self.matchingActiveConnectionIDs(in: Array(tracked.values), for: overrides)
    }

    private nonisolated static func matchingActiveConnectionIDs(
        in connections: [TrackedConnection],
        for overrides: [RuleOverride]
    ) -> [String] {
        var ids: [String] = []
        for conn in connections where conn.isActive {
            for rule in overrides {
                if connectionMatches(conn, rule: rule) {
                    ids.append(conn.id)
                    break
                }
            }
        }
        return ids
    }

    private nonisolated static func connectionMatches(_ conn: TrackedConnection, rule: RuleOverride) -> Bool {
        rule.matches(host: conn.host, rawProcess: conn.rawProcess, processPath: conn.processPath)
    }

    // MARK: - Poll Real Mihomo Socket

    func pollOnce(forceUIRebuild: Bool = false) {
        guard !isDemoMode else { return }
        if isPollingInFlight && !forceUIRebuild {
            return
        }
        isPollingInFlight = true
        configReloadCounter += 1
        let reloadThreshold = isDrawerVisible ? 25 : 12
        if configReloadCounter >= reloadThreshold {
            configReloadCounter = 0
            loadLocalConfigMetadata()
            refreshMountStatusAsync()
        }

        let client = self.mihomoClient
        let needProxies = isDrawerVisible || forceUIRebuild || quota.activeNode == "…" || quota.activeNode == "读取中…" || quota.activeNode.isEmpty || proxyNodes.isEmpty
        let shouldCheckMount = !hasCheckedInitialMountStatus || ((mountStatus == .mountedPendingReload) && (isDrawerVisible || forceUIRebuild))
        let scriptPath = self.activeScriptPath
        let manager = self.ruleManager

        if isDrawerVisible {
            refreshMihomoRulesIfNeeded(force: false)
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let connResp = client.fetchConnections()
            let proxyResp = needProxies ? client.fetchProxies() : nil
            let updatedMount: RuleMountStatus? = shouldCheckMount
                ? manager.checkMountStatus(scriptPath: scriptPath)
                : nil

            Task { @MainActor in
                guard let self else { return }
                self.isPollingInFlight = false
                if let updatedMount {
                    self.hasCheckedInitialMountStatus = true
                    if self.mountStatus != updatedMount {
                        self.mountStatus = updatedMount
                    }
                }
                guard let connResp else {
                    self.hasCheckedInitialMountStatus = true
                    if self.isConnected || self.lastPollError == nil {
                        self.isConnected = false
                        self.directLatencyProbeGen &+= 1
                        if self.directLatencyMs != nil { self.directLatencyMs = nil }
                        if self.isDirectUnreachable { self.isDirectUnreachable = false }
                        self.staticIPHealthTracker.clearFailureStreak()
                        self.nextStaticIPHealthRetryDate = nil
                        self.lastPollError = L10n.t(
                            "Cannot connect to Clash Verge core. Make sure Clash Verge Rev is running.",
                            "未连上 Clash Verge 内核（请确认 Clash Verge 正在运行）"
                        )
                    }
                    self.recomputeGuardDegradedState()
                    return
                }
                if !self.isConnected { self.isConnected = true }
                if self.lastPollError != nil { self.lastPollError = nil }
                self.recomputeGuardDegradedState()

                if let proxies = proxyResp?.proxies {
                    self.updateProxyInventory(from: proxies)
                }

                let now = Date()
                let dlTotal = connResp.downloadTotal ?? 0
                let ulTotal = connResp.uploadTotal ?? 0
                if self.isDrawerVisible || forceUIRebuild,
                   let prevDl = self.lastDownloadTotal,
                   let prevUl = self.lastUploadTotal,
                   let prevDate = self.lastPollDate {
                    let dt = max(0.2, now.timeIntervalSince(prevDate))
                    self.downloadSpeedBps = Double(max(0, dlTotal - prevDl)) / dt
                    self.uploadSpeedBps = Double(max(0, ulTotal - prevUl)) / dt
                }
                self.lastDownloadTotal = dlTotal
                self.lastUploadTotal = ulTotal
                self.lastPollDate = now

                self.ingestConnections(connResp.connections ?? [], at: now, forceUIRebuild: forceUIRebuild)
            }
        }
    }

    private func ingestConnections(_ rawList: [MihomoConnection], at now: Date, forceUIRebuild: Bool) {
        var seenActive = Set<String>()
        var innerCount = 0
        var activeSamples: [ProxyConnectionSample] = []
        let dedicatedNames = effectiveDedicatedProxyNames

        for c in rawList {
            if ConnectionClassifier.isInnerRelay(c) {
                innerCount += 1
                continue
            }

            let meta = c.metadata
            seenActive.insert(c.id)
            let chains = c.chains ?? []
            let inboundName = meta.inboundName ?? ""
            let isRejected = chains.contains { $0.uppercased().hasPrefix("REJECT") }

            let lane = ConnectionClassifier.classifyLane(
                chains: chains,
                inboundName: inboundName,
                dedicatedProxyNames: dedicatedNames,
                dedicatedListenerNames: dedicatedListenerNames,
                dedicatedEnabled: settings.enableDedicatedLane
            )

            let rawProc = meta.process ?? ""
            let procPath = meta.processPath ?? ""
            let host = firstNonEmpty(meta.host, meta.sniffHost, meta.destinationIP) ?? L10n.t("Unknown host", "未知目标")
            let friendlyApp = ConnectionClassifier.normalizeAppName(
                process: rawProc,
                processPath: procPath,
                inboundName: inboundName,
                dedicatedListeners: bypassSummary.dedicatedListeners
            )
            let exitNode = chains.first ?? (lane == .direct ? "DIRECT" : quota.activeNode)
            let ruleTypeUpper = (c.rule ?? "").uppercased()
            let isFallback = ruleTypeUpper == "MATCH"
                || ruleTypeUpper == "FINAL"
                || chains.contains {
                    $0.contains("漏网之鱼")
                        || $0.localizedCaseInsensitiveContains("fallback")
                        || $0.localizedCaseInsensitiveContains("final")
                }
            let upBytes = c.upload ?? 0
            let downBytes = c.download ?? 0

            activeSamples.append(ProxyConnectionSample(
                id: c.id,
                baseAppName: friendlyApp,
                host: host,
                processPath: procPath,
                rawProcess: rawProc,
                lane: lane,
                isRejected: isRejected,
                exitNode: exitNode,
                totalBytes: upBytes + downBytes
            ))

            tracked[c.id] = TrackedConnection(
                id: c.id,
                lane: lane,
                isRejected: isRejected,
                appName: friendlyApp,
                rawProcess: rawProc,
                processPath: procPath,
                host: host,
                rule: c.rule ?? "",
                rulePayload: c.rulePayload ?? "",
                inboundName: inboundName,
                exitNode: exitNode,
                isFallback: isFallback,
                isLeak: false,
                upload: upBytes,
                download: downBytes,
                isActive: true,
                lastSeen: now
            )
        }

        let eval = alertEngine.evaluate(connections: activeSamples, quota: quota, now: now)
        for leakID in eval.leakingConnectionIDs {
            tracked[leakID]?.isLeak = true
        }

        for (id, var item) in tracked {
            if !seenActive.contains(id) {
                item.isActive = false
                if now.timeIntervalSince(item.lastSeen) > historyTTL {
                    tracked.removeValue(forKey: id)
                } else {
                    tracked[id] = item
                }
            }
        }

        if self.innerFilteredCount != innerCount {
            self.innerFilteredCount = innerCount
        }

        let prevSpikes = self.spikingAppBytes
        if self.quotaGuardStatus != eval.quotaStatus {
            self.quotaGuardStatus = eval.quotaStatus
        }
        if self.spikingAppBytes != eval.spikingAppBytes {
            self.spikingAppBytes = eval.spikingAppBytes
        }
        let sampleByID = Dictionary(uniqueKeysWithValues: activeSamples.map { ($0.id, $0) })
        let guardActive = settings.enableDedicatedLane && settings.enableHighRiskGuard
        let leakingSamples = eval.leakingConnectionIDs.compactMap { sampleByID[$0] }

        // Pass 1: Resolve all leaking samples into candidate overrides (with DOMAIN-SUFFIX
        // auto-upgrade when >= 2 distinct subdomains under a whitelisted high-risk parent leak).
        let resolution = Self.resolveAutoPullbackBatch(
            samples: leakingSamples,
            keywords: settings.highRiskKeywords,
            tunExcludedRawCIDRs: bypassSummary.tunExcludedRawCIDRs,
            currentOverrides: managedOverrides,
            observedSubdomainsByParent: &leakingSubdomainsByParent,
            now: now
        )

        // Pass 2: Real post-commit verification against live /connections.
        var activeLeakingTargetIDs = Set<String>()
        let dedicatedOverrides = managedOverrides.filter { $0.lane == .dedicated }
        for sample in leakingSamples {
            if let candidate = resolution.candidateByConnectionID[sample.id] {
                activeLeakingTargetIDs.insert(candidate.id)
            }
            for rule in dedicatedOverrides where rule.matches(host: sample.host, rawProcess: sample.rawProcess, processPath: sample.processPath) {
                activeLeakingTargetIDs.insert(rule.id)
            }
        }
        let verifyOutcome = autoPullbackTracker.verifyPending(activeLeakingTargetIDs: activeLeakingTargetIDs, now: now)
        if !verifyOutcome.verifiedHealedIDs.isEmpty {
            let healedSet = Set(verifyOutcome.verifiedHealedIDs)
            let healedRules = managedOverrides.filter { healedSet.contains($0.id) }
            clearInactiveResolvedLeaks(coveredBy: healedRules)
        }
        if !verifyOutcome.persistentlyFailedIDs.isEmpty {
            let failedLabels = verifyOutcome.persistentlyFailedIDs.compactMap { autoPullbackTracker.entries[$0]?.displayLabel }
            let joined = failedLabels.isEmpty ? L10n.t("High-risk target", "高危目标") : failedLabels.joined(separator: ", ")
            onAlertTriggered?(
                L10n.t("AI Auto-Heal Exhausted", "高危 AI 连续自动拉回失败"),
                L10n.t(
                    "\(joined) is still leaking after \(AutoPullbackRetryTracker.defaultMaxAttempts) auto-heal attempts. Persistent red alert active.",
                    "\(joined) 连续 \(AutoPullbackRetryTracker.defaultMaxAttempts) 次自动拉回后仍走偏，已保持常驻红灯告警。"
                ),
                true
            )
        }
        // Clear persistent failure badge if the failed target is now cleanly observed on Dedicated lane with no leaks.
        if autoPullbackTracker.hasPersistentFailures {
            let persistentIDs = autoPullbackTracker.entries.compactMap { $0.value.isPersistentlyFailed ? $0.key : nil }
            for pid in persistentIDs where !activeLeakingTargetIDs.contains(pid) {
                if let rule = dedicatedOverrides.first(where: { $0.id == pid }),
                   activeSamples.contains(where: { $0.lane == .dedicated && !$0.isRejected && rule.matches(host: $0.host, rawProcess: $0.rawProcess, processPath: $0.processPath) }) {
                    autoPullbackTracker.clear(targetID: pid)
                }
            }
        }
        let nextPersistentFailure = autoPullbackTracker.primaryPersistentFailureLabel
        if persistentAutoHealFailureLabel != nextPersistentFailure {
            persistentAutoHealFailureLabel = nextPersistentFailure
        }

        // Pass 3: Collect all eligible auto-pullback candidates into ONE atomic batch commit.
        var batchCandidates: [RuleOverride] = []
        var batchCandidateIDs = Set<String>()
        var batchSamples: [ProxyConnectionSample] = []
        var scheduledAutoPullbackConnIDs = Set<String>()
        var silentAlertSuppressionKeys = Set<String>()
        var escalationReasonBySampleKey: [String: String] = [:]

        if guardActive && settings.autoPullbackHighRiskLeaks {
            for sample in leakingSamples {
                let sampleKey = "\(sample.baseAppName)|\(sample.host.lowercased())"
                guard mountStatus == .ready else {
                    escalationReasonBySampleKey[sampleKey] = L10n.t("Hot-reroute is not ready", "一键改分流未就绪，无法自动拉回")
                    continue
                }
                if let reason = resolution.blockedReasonByConnectionID[sample.id] {
                    escalationReasonBySampleKey[sampleKey] = reason
                    continue
                }
                guard let candidate = resolution.candidateByConnectionID[sample.id] else { continue }

                if inFlightAutoPullbackIDs.contains(candidate.id) {
                    silentAlertSuppressionKeys.insert(sampleKey)
                    alertEngine.clearLeakCooldown(appName: sample.baseAppName, host: sample.host)
                    continue
                }

                switch autoPullbackTracker.eligibility(for: candidate.id, now: now) {
                case .allowed:
                    if batchCandidateIDs.insert(candidate.id).inserted {
                        batchCandidates.append(candidate)
                    }
                    batchSamples.append(sample)
                    scheduledAutoPullbackConnIDs.insert(sample.id)
                    silentAlertSuppressionKeys.insert(sampleKey)
                    alertEngine.clearLeakCooldown(appName: sample.baseAppName, host: sample.host)
                case .pendingVerification:
                    silentAlertSuppressionKeys.insert(sampleKey)
                    alertEngine.clearLeakCooldown(appName: sample.baseAppName, host: sample.host)
                case .inBackoff(let remaining):
                    let sec = max(1, Int(ceil(remaining)))
                    escalationReasonBySampleKey[sampleKey] = L10n.t(
                        "Still leaking; retrying auto-heal in \(sec)s",
                        "自动拉回后仍走偏，\(sec) 秒后短退避重试"
                    )
                case .exhausted:
                    escalationReasonBySampleKey[sampleKey] = L10n.t(
                        "Still leaking after \(AutoPullbackRetryTracker.defaultMaxAttempts) retries",
                        "已重试 \(AutoPullbackRetryTracker.defaultMaxAttempts) 次仍走偏，请手动核查"
                    )
                }
            }

            if !batchCandidates.isEmpty {
                if !isApplyingRuleChange {
                    dispatchBatchAutoPullback(candidates: batchCandidates, samples: batchSamples, at: now)
                } else {
                    // Busy applying another mutation right now: let strict kill protect them this tick
                    // and retry the batch on the next tick.
                    scheduledAutoPullbackConnIDs.removeAll()
                }
            }
        }

        // Pass 4: Emit notifications (suppressing duplicates for silently auto-healed targets).
        for event in eval.events {
            if case .highRiskLeak(let appName, let host, let exitNode) = event.kind,
               guardActive,
               settings.autoPullbackHighRiskLeaks {
                let sampleKey = "\(appName)|\(host.lowercased())"
                if silentAlertSuppressionKeys.contains(sampleKey) {
                    continue
                }
                if let reason = escalationReasonBySampleKey[sampleKey] {
                    let killNote = settings.strictKillUnresolvedLeaks
                        ? L10n.t(" · Active socket dropped", " · 已强硬断连止血")
                        : ""
                    onAlertTriggered?(
                        L10n.t("AI Auto-Heal Failed", "高危 AI 自动拉回失败告警"),
                        L10n.t(
                            "\(appName) accessed \(host) via \(exitNode) (\(reason)\(killNote))",
                            "\(appName) 访问 \(host) 走了 \(exitNode)（\(reason)\(killNote)）"
                        ),
                        true
                    )
                    continue
                }
            }
            onAlertTriggered?(event.title, event.body, event.isCritical)
        }

        // Pass 5: Fail-Closed strict kill for unresolved leaking connections and verified exit-IP drift.
        let strictKillIDs = AlertGuardEngine.selectStrictKillConnectionIDs(
            leakingConnectionIDs: eval.leakingConnectionIDs,
            scheduledAutoPullbackConnectionIDs: scheduledAutoPullbackConnIDs,
            guardActive: guardActive,
            strictKillEnabled: settings.strictKillUnresolvedLeaks
        )
        let driftKillActive = settings.enableDedicatedLane
            && settings.enableExitIPDriftCheck
            && settings.strictKillUnresolvedLeaks
            && isExitIPDrifted
        let driftKillIDs = AlertGuardEngine.selectDriftKillConnectionIDs(
            samples: activeSamples,
            driftKillActive: driftKillActive
        )
        let allKillIDs = Array(Set(strictKillIDs).union(driftKillIDs)).sorted()
        if !allKillIDs.isEmpty {
            strictKillLeakingConnections(
                allKillIDs,
                at: now,
                isDriftKill: driftKillActive && !driftKillIDs.isEmpty && strictKillIDs.isEmpty
            )
        }

        checkAndRolloverStaticIPCycleIfNeeded(at: now)
        checkStaticIPHealthIfNeeded(at: now)
        checkDirectLatencyIfNeeded(at: now)
        checkExitIPDriftIfNeeded(at: now)
        if let heal = recentAutoHeal, now.timeIntervalSince(heal.healedAt) > 1800 {
            recentAutoHeal = nil
        }

        let anyLeakNow = tracked.values.contains(where: \.isLeak)
        let spikeChanged = (prevSpikes != eval.spikingAppBytes)
        if isDrawerVisible || forceUIRebuild || spikeChanged || anyLeakNow != (activeLeakItem != nil) {
            rebuildPublishedLanes()
        }
    }

    struct AutoPullbackBatchResolution: Sendable {
        var candidateByConnectionID: [String: RuleOverride] = [:]
        var blockedReasonByConnectionID: [String: String] = [:]
    }

    /// Resolves a tick's leaking connections into deduplicated `RuleOverride` candidates.
    /// Automatically upgrades to `DOMAIN-SUFFIX,<parent>` when >= 2 distinct subdomains under
    /// a whitelisted, non-public-suffix high-risk parent domain have been observed leaking.
    nonisolated static func resolveAutoPullbackBatch(
        samples: [ProxyConnectionSample],
        keywords: [String],
        tunExcludedRawCIDRs: [String],
        currentOverrides: [RuleOverride],
        observedSubdomainsByParent: inout [String: Set<String>],
        now: Date = Date()
    ) -> AutoPullbackBatchResolution {
        var result = AutoPullbackBatchResolution()
        guard !samples.isEmpty else { return result }

        // Seed observed subdomains from existing dedicated exact-domain overrides + current tick leaks.
        for sample in samples {
            guard !ClashConfigReader.isIPv4(sample.host, containedInAnyCIDR: tunExcludedRawCIDRs),
                  !RouteSimulator.isLoopbackHost(sample.host) else {
                continue
            }
            let matchedByProcess = AlertGuardEngine.isHighRiskTarget(
                host: "",
                processPath: sample.processPath,
                rawProcess: sample.rawProcess,
                keywords: keywords
            )
            let safeForAppRule = AlertGuardEngine.isSafeAutoAppProcess(
                rawProcess: sample.rawProcess,
                processPath: sample.processPath,
                keywords: keywords
            )
            if matchedByProcess && safeForAppRule {
                continue
            }
            if let parent = AlertGuardEngine.safeHighRiskParentDomain(for: sample.host, keywords: keywords) {
                var set = observedSubdomainsByParent[parent] ?? Set<String>()
                for existing in currentOverrides where existing.lane == .dedicated && existing.matchType == .domain {
                    let h = existing.value.lowercased()
                    if h == parent || h.hasSuffix("." + parent) {
                        set.insert(h)
                    }
                }
                set.insert(sample.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                observedSubdomainsByParent[parent] = set
            }
        }

        let existingDedicatedSuffixes = Set(
            currentOverrides
                .filter { $0.lane == .dedicated && $0.matchType == .domainSuffix }
                .map { $0.value.lowercased() }
        )

        for sample in samples {
            if ClashConfigReader.isIPv4(sample.host, containedInAnyCIDR: tunExcludedRawCIDRs)
                || RouteSimulator.isLoopbackHost(sample.host) {
                result.blockedReasonByConnectionID[sample.id] = L10n.t("Address bypasses Clash rule engine", "该地址绕开 Clash 规则引擎，无法自动拉回")
                continue
            }

            let matchedByProcess = AlertGuardEngine.isHighRiskTarget(
                host: "",
                processPath: sample.processPath,
                rawProcess: sample.rawProcess,
                keywords: keywords
            )
            let safeForAppRule = AlertGuardEngine.isSafeAutoAppProcess(
                rawProcess: sample.rawProcess,
                processPath: sample.processPath,
                keywords: keywords
            )

            let built: Result<RuleOverride, RerouteError>
            if matchedByProcess && safeForAppRule {
                built = RuleOverrideManager.buildRuleOverride(
                    scope: .app,
                    host: sample.host,
                    rawProcess: sample.rawProcess,
                    processPath: sample.processPath,
                    appDisplayName: sample.baseAppName,
                    targetLane: .dedicated,
                    now: now
                )
            } else if AlertGuardEngine.isStrictHighRiskDomain(host: sample.host, keywords: keywords) {
                if let parent = AlertGuardEngine.safeHighRiskParentDomain(for: sample.host, keywords: keywords),
                   existingDedicatedSuffixes.contains(parent) || (observedSubdomainsByParent[parent]?.count ?? 0) >= 2 {
                    built = RuleOverrideManager.buildDomainSuffixOverride(
                        parentDomain: parent,
                        targetLane: .dedicated,
                        now: now
                    )
                } else {
                    built = RuleOverrideManager.buildRuleOverride(
                        scope: .domain,
                        host: sample.host,
                        rawProcess: sample.rawProcess,
                        processPath: sample.processPath,
                        appDisplayName: sample.baseAppName,
                        targetLane: .dedicated,
                        now: now
                    )
                }
            } else {
                result.blockedReasonByConnectionID[sample.id] = L10n.t("Generic runtime or fuzzy keyword; confirm manually", "命中通用运行环境或模糊关键词，为避免误写规则请手动确认")
                continue
            }

            switch built {
            case .success(let candidate):
                result.candidateByConnectionID[sample.id] = candidate
            case .failure:
                result.blockedReasonByConnectionID[sample.id] = L10n.t("Missing process or domain identity", "缺少可用进程或域名标识，无法自动拉回")
            }
        }

        return result
    }

    private func dispatchBatchAutoPullback(
        candidates: [RuleOverride],
        samples: [ProxyConnectionSample],
        at now: Date
    ) {
        guard !candidates.isEmpty else { return }
        for c in candidates {
            inFlightAutoPullbackIDs.insert(c.id)
            autoPullbackTracker.recordAttemptStarted(targetID: c.id, displayLabel: c.displayLabel, now: now)
        }

        var connIDSet = Set(matchingActiveConnectionIDs(for: candidates))
        for s in samples { connIDSet.insert(s.id) }
        let connIDs = Array(connIDSet)
        let laneTitle = dedicatedLaneDisplayName
        let blockUDP = settings.dedicatedBlockUDP
        let strictKillOnFailure = settings.strictKillUnresolvedLeaks
        isApplyingRuleChange = true
        let manager = ruleManager
        let candidateIDs = candidates.map(\.id)
        let primaryLabel = candidates.count == 1
            ? candidates[0].displayLabel
            : L10n.t("\(candidates.count) targets (\(candidates[0].displayLabel)…)", "\(candidates.count) 项（\(candidates[0].displayLabel) 等）")
        let primaryRuleID = candidates[0].id

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = manager.applyReroutes(
                overrides: candidates,
                matchingConnectionIDs: connIDs,
                laneLabel: laneTitle,
                blockDedicatedUDP: blockUDP
            )
            Task { @MainActor in
                guard let self else { return }
                self.isApplyingRuleChange = false
                for id in candidateIDs {
                    self.inFlightAutoPullbackIDs.remove(id)
                }
                self.syncOverrideStateFromManager(isFromAutoHeal: true)

                switch result {
                case .success(let summary):
                    // Do NOT blindly clear active leak flags: mark pending verification so the
                    // immediate next /connections poll confirms whether the leak truly stopped.
                    for id in candidateIDs {
                        self.autoPullbackTracker.markPendingVerification(targetID: id)
                    }
                    self.clearInactiveResolvedLeaks(coveredBy: candidates)
                    let connTextEN = summary.closedConnections > 0 ? ", closed \(summary.closedConnections) old conn(s)" : ""
                    let connTextZH = summary.closedConnections > 0 ? "，已断开 \(summary.closedConnections) 条旧连接" : ""
                    self.recentAutoHeal = RecentAutoHealRecord(
                        targetLabel: primaryLabel,
                        ruleID: primaryRuleID,
                        mutationGeneration: self.ruleMutationGeneration,
                        healedAt: Date()
                    )
                    let udpNoteEN = blockUDP ? " (UDP blocked, " : " ("
                    let udpNoteZH = blockUDP ? "（同步禁 UDP，" : "（"
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t(
                            "Auto-healed \(primaryLabel) → \(laneTitle)\(udpNoteEN)\(summary.elapsedMs)ms verified\(connTextEN))",
                            "已自动拉回「\(primaryLabel)」至\(laneTitle)\(udpNoteZH)\(summary.elapsedMs)ms 生效\(connTextZH)）"
                        ),
                        isError: false,
                        showUndo: self.canUndo
                    )
                    self.refreshMihomoRulesIfNeeded(force: true)
                    self.pollOnce(forceUIRebuild: true)

                case .failure(let err):
                    for id in candidateIDs {
                        _ = self.autoPullbackTracker.markCommitFailed(targetID: id)
                    }
                    self.persistentAutoHealFailureLabel = self.autoPullbackTracker.primaryPersistentFailureLabel
                    if strictKillOnFailure && !connIDs.isEmpty {
                        self.strictKillLeakingConnections(connIDs, at: Date())
                    }
                    let firstSample = samples.first
                    let appName = firstSample?.baseAppName ?? primaryLabel
                    let host = firstSample?.host ?? primaryLabel
                    let exitNode = firstSample?.exitNode ?? ""
                    self.onAlertTriggered?(
                        L10n.t("AI Auto-Heal Failed", "高危 AI 自动拉回失败告警"),
                        L10n.t(
                            "\(appName) accessed \(host) via \(exitNode); auto-heal failed: \(err.localizedDescription)",
                            "\(appName) 访问 \(host) 走了 \(exitNode)，自动拉回失败：\(err.localizedDescription)"
                        ),
                        true
                    )
                    self.feedbackToast = ActionFeedbackToast(
                        message: L10n.t(
                            "Auto-heal for \(primaryLabel) failed: \(err.localizedDescription)",
                            "自动拉回「\(primaryLabel)」失败：\(err.localizedDescription)"
                        ),
                        isError: true,
                        showUndo: false
                    )
                    self.refreshMountStatusAsync()
                }
            }
        }
    }

    private func strictKillLeakingConnections(_ ids: [String], at now: Date, isDriftKill: Bool = false) {
        let targets = ids.filter { !inFlightStrictKillIDs.contains($0) }
        guard !targets.isEmpty else { return }
        for id in targets {
            inFlightStrictKillIDs.insert(id)
        }

        let client = mihomoClient
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var killed = 0
            for id in targets {
                if case .success = client.closeConnection(id: id) {
                    killed += 1
                }
            }
            Task { @MainActor in
                guard let self else { return }
                for id in targets {
                    self.inFlightStrictKillIDs.remove(id)
                }
                if killed > 0, now.timeIntervalSince(self.lastStrictKillToastDate) >= 10 {
                    self.lastStrictKillToastDate = now
                    let msg = isDriftKill
                        ? L10n.t(
                            "Exit IP drifted: dropped \(killed) dedicated connection(s)",
                            "出口 IP 漂移：已主动掐断 \(killed) 条专属连接"
                        )
                        : L10n.t(
                            "Fail-closed: dropped \(killed) unresolved leaking connection(s)",
                            "强硬止血：已主动掐断 \(killed) 条走偏连接"
                        )
                    self.feedbackToast = ActionFeedbackToast(
                        message: msg,
                        isError: true,
                        showUndo: false
                    )
                }
            }
        }
    }

    private func rebuildPublishedLanes() {
        var rejected = 0
        var buckets: [String: [TrackedConnection]] = [:]

        for item in tracked.values {
            if item.isRejected {
                if item.isActive { rejected += 1 }
                continue
            }
            let domainKey = ConnectionClassifier.rootDomain(item.host)
            let shouldSplit = splitByDomainApps.contains(item.appName)
            let key = shouldSplit
                ? "\(item.lane.rawValue)|\(item.appName)|\(domainKey)"
                : "\(item.lane.rawValue)|\(item.appName)"
            buckets[key, default: []].append(item)
        }

        var groupedByLane: [RouteLane: [LaneGroupItem]] = [.dedicated: [], .proxy: [], .direct: []]

        for (key, list) in buckets {
            guard let first = list.first else { continue }
            let lane = first.lane
            let activeCount = list.filter(\.isActive).count
            let recentCount = list.count - activeCount
            let totalBytes = list.reduce(Int64(0)) { $0 + $1.download + $1.upload }
            let lastSeen = list.map(\.lastSeen).max() ?? Date()
            let hasLeak = list.contains(where: \.isLeak)
            let hasFallback = list.contains(where: \.isFallback)

            var byHost: [String: [TrackedConnection]] = [:]
            for c in list { byHost[c.host, default: []].append(c) }
            let rawDomainDetails: [ConnectionDomainDetail] = byHost.map { host, clist in
                let sample = clist.first!
                return ConnectionDomainDetail(
                    id: "\(key)|\(host)",
                    host: host,
                    ruleSummary: humanRuleDescription(
                        rule: sample.rule,
                        payload: sample.rulePayload,
                        inbound: sample.inboundName,
                        exitNode: sample.exitNode,
                        isFallback: sample.isFallback
                    ),
                    activeCount: clist.filter(\.isActive).count,
                    recentCount: clist.filter { !$0.isActive }.count,
                    totalBytes: clist.reduce(0) { $0 + $1.download + $1.upload }
                )
            }

            let domainDetails = stabilizer.sortDomains(
                rawDomainDetails,
                bucketKey: key,
                freezeOrder: isDrawerVisible
            )

            let primaryDomain = domainDetails.first?.host ?? first.host
            let displayApp: String
            if splitByDomainApps.contains(first.appName) {
                displayApp = "\(first.appName) · \(ConnectionClassifier.rootDomain(primaryDomain))"
            } else {
                displayApp = first.appName
            }

            let isDedicated = dedicatedListenerNames.contains(first.inboundName)
                || bypassSummary.dedicatedListeners.contains(where: { $0.name == first.inboundName })
            let isTunBypass = ClashConfigReader.isIPv4(primaryDomain, containedInAnyCIDR: bypassSummary.tunExcludedRawCIDRs)
            let isShortOnly = activeCount == 0
            let spikeBytes = (lane != .direct) ? (spikingAppBytes[first.appName] ?? 0) : 0
            let tag: String
            if hasLeak {
                tag = L10n.t("AI Leak", "高危走偏")
            } else if spikeBytes > 0 {
                tag = L10n.t("5m +\(formatBytes(spikeBytes))", "5分暴增 \(formatBytes(spikeBytes))")
            } else if isShortOnly {
                tag = relativeAgeString(since: lastSeen)
            } else if isDedicated {
                tag = L10n.t("Listener", "专属端口")
            } else if first.rule == "RuleSet" && first.rulePayload.hasPrefix("cvh-") {
                tag = L10n.t("HUD Rule", "HUD 规则")
            } else if hasFallback {
                tag = L10n.t("Fallback", "兜底匹配")
            } else {
                tag = conciseRuleTag(rule: first.rule, payload: first.rulePayload, lane: lane)
            }

            let samplePath = list.first(where: { !$0.processPath.isEmpty })?.processPath ?? ""
            let sampleRawProcess = list.first(where: { !$0.rawProcess.isEmpty })?.rawProcess ?? ""
            let isFrontApp = !recentFrontmostAppName.isEmpty
                && matchesFrontmostApp(appName: first.appName, frontmost: recentFrontmostAppName)

            let item = LaneGroupItem(
                id: key,
                lane: lane,
                appName: displayApp,
                rawProcess: sampleRawProcess,
                sampleProcessPath: samplePath,
                inboundName: first.inboundName,
                primaryDomain: primaryDomain,
                domains: domainDetails,
                activeCount: activeCount,
                recentCount: recentCount,
                totalBytes: totalBytes,
                lastSeen: lastSeen,
                tag: tag,
                isShortLivedOnly: isShortOnly,
                isLeak: hasLeak,
                isFallback: hasFallback,
                isCurrentApp: isFrontApp,
                isDedicatedListener: isDedicated,
                isTunBypassed: isTunBypass,
                matchedRuleHint: domainDetails.first?.ruleSummary ?? "",
                exitNode: first.exitNode,
                spikeBytesInWindow: spikeBytes
            )
            groupedByLane[lane, default: []].append(item)
        }

        self.dedicatedItems = stabilizer.sortItems(groupedByLane[.dedicated] ?? [], freezeOrder: isDrawerVisible)
        self.proxyItems = stabilizer.sortItems(groupedByLane[.proxy] ?? [], freezeOrder: isDrawerVisible)
        self.directItems = stabilizer.sortItems(groupedByLane[.direct] ?? [], freezeOrder: isDrawerVisible)
        self.rejectedCount = rejected
        self.activeLeakItem = settings.enableDedicatedLane
            ? (self.proxyItems + self.directItems).first(where: \.isLeak)
            : nil
    }

    func loadLocalConfigMetadata() {
        let initialSnapshot = configReader.loadSnapshot(
            preserving: self.quota,
            configuredDedicatedProxies: Set(settings.dedicatedProxyNames.filter { !$0.isEmpty })
        )
        self.discoveredCustomProxyNames = initialSnapshot.customProxyNames

        // Re-evaluate snapshot with effectiveDedicatedProxyNames when dedicated lane adopts custom proxies
        let effectiveDedicated = effectiveDedicatedProxyNames
        let snapshot: ClashConfigSnapshot
        if settings.enableDedicatedLane && settings.dedicatedProxyNames.isEmpty && !effectiveDedicated.isEmpty {
            snapshot = configReader.loadSnapshot(
                preserving: self.quota,
                configuredDedicatedProxies: effectiveDedicated
            )
        } else {
            snapshot = initialSnapshot
        }

        self.quota = snapshot.quota
        self.dedicatedListenerNames = snapshot.dedicatedListenerNames
        self.clashBaseRules = snapshot.unifiedRules
        self.bypassSummary = snapshot.bypassSummary
        self.activeScriptPath = snapshot.activeScriptPath
        self.activeScriptIsGlobalFallback = snapshot.activeScriptIsGlobalFallback

        if !settings.mainSelectorGroupOverride.isEmpty {
            self.mainSelectorGroupName = settings.mainSelectorGroupOverride
        } else if !snapshot.mainSelectorGroupName.isEmpty && self.mainSelectorGroupName.isEmpty {
            self.mainSelectorGroupName = snapshot.mainSelectorGroupName
        }
        recomputeMountedScriptOutdated()
    }

    // MARK: - Formatting & Heuristics

    private func firstNonEmpty(_ values: String?...) -> String? {
        for v in values {
            if let s = v?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                return s
            }
        }
        return nil
    }

    private func conciseRuleTag(rule: String, payload: String, lane: RouteLane) -> String {
        switch rule {
        case "RuleSet": return payload.hasPrefix("cvh-") ? L10n.t("HUD Rule", "HUD 规则") : L10n.t("Rule Set", "规则集")
        case "ProcessPathRegex", "ProcessName": return L10n.t("Process", "进程规则")
        case "DomainSuffix", "Domain": return lane == .direct ? L10n.t("Direct", "域名直连") : L10n.t("Domain", "域名规则")
        case "DomainKeyword": return L10n.t("Keyword", "关键词规则")
        case "GeoIP": return "GeoIP"
        case "IPCIDR", "IPCIDR6": return L10n.t("IP CIDR", "IP 段规则")
        default: return lane == .dedicated ? L10n.t("Dedicated", "专属通道") : (lane == .direct ? L10n.t("Direct", "直连") : L10n.t("Proxy", "代理"))
        }
    }

    private func humanRuleDescription(rule: String, payload: String, inbound: String, exitNode: String, isFallback: Bool) -> String {
        if let listener = bypassSummary.dedicatedListeners.first(where: { $0.name == inbound }) {
            return L10n.t("Local port \(listener.port) → \(exitNode)", "通过本地 \(listener.port) 专属端口直达 \(exitNode)")
        }
        if isFallback {
            return L10n.t("Fallback MATCH → \(exitNode)", "未命中特定规则 → MATCH 兜底 → \(exitNode)")
        }
        if rule.isEmpty {
            return L10n.t("Exit: \(exitNode)", "出口：\(exitNode)")
        }
        let p = payload.isEmpty ? "" : " (\(payload))"
        return L10n.t("Matched \(rule)\(p) → \(exitNode)", "命中 \(rule)\(p) → \(exitNode)")
    }

    private func matchesFrontmostApp(appName: String, frontmost: String) -> Bool {
        let a = appName.lowercased()
        let f = frontmost.lowercased()
        if f.contains("chrome") && a.contains("chrome") { return true }
        if (f.contains("lark") || f.contains("feishu") || f.contains("飞书")) && a.contains("lark") { return true }
        if f.contains("android studio") && a.contains("android studio") { return true }
        if f.contains("qemu") && a.contains("emulator") { return true }
        return a == f || f.contains(a)
    }

    private func relativeAgeString(since date: Date) -> String {
        let sec = max(1, Int(Date().timeIntervalSince(date)))
        if sec < 60 { return L10n.t("\(sec)s ago", "\(sec)秒前·短连接") }
        return L10n.t("\(sec / 60)m ago", "\(sec / 60)分钟前·短连接")
    }
}

// MARK: - Byte Formatters

func formatBytes(_ bytes: Int64) -> String {
    let b = Double(max(0, bytes))
    if b < 1024 { return "\(Int(b)) B" }
    if b < 1_048_576 { return String(format: "%.1f KB", b / 1024) }
    if b < 1_073_741_824 { return String(format: "%.1f MB", b / 1_048_576) }
    return String(format: "%.2f GB", b / 1_073_741_824)
}

func formatSpeed(_ bps: Double) -> String {
    if bps < 1024 { return "\(Int(bps)) B/s" }
    if bps < 1_048_576 { return String(format: "%.0f KB/s", bps / 1024) }
    return String(format: "%.1f MB/s", bps / 1_048_576)
}
