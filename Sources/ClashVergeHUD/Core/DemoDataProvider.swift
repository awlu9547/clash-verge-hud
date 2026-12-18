import Foundation
import AppKit
import SwiftUI

enum DemoInitialStage: String, Sendable {
    case pill
    case peek
    case drawer
    case nodes
    case sim
    case rules
    case settings
}

struct DemoLaunchOptions: Equatable, Sendable {
    let enabled: Bool
    let language: AppLanguage?
    let initialStage: DemoInitialStage
    let threeLaneMode: Bool
    let appearance: String? // "dark" or "light"
    let pinned: Bool
    let snapshotDir: String?

    static let disabled = DemoLaunchOptions(
        enabled: false,
        language: nil,
        initialStage: .pill,
        threeLaneMode: true,
        appearance: nil,
        pinned: false,
        snapshotDir: nil
    )

    static func parse(arguments: [String] = CommandLine.arguments) -> DemoLaunchOptions {
        var enabled = false
        var language: AppLanguage? = nil
        var stage: DemoInitialStage = .drawer
        var threeLane = true
        var appearance: String? = nil
        var pinned = false
        var snapshotDir: String? = nil

        var idx = 1
        while idx < arguments.count {
            let arg = arguments[idx]
            switch arg {
            case "--demo":
                enabled = true
            case "--pinned":
                pinned = true
            case "--lang":
                if idx + 1 < arguments.count {
                    idx += 1
                    let val = arguments[idx].lowercased()
                    if val == "en" { language = .en }
                    else if val == "zh" || val == "zh-hans" { language = .zhHans }
                    else if val == "system" { language = .system }
                }
            case "--stage":
                if idx + 1 < arguments.count {
                    idx += 1
                    if let parsed = DemoInitialStage(rawValue: arguments[idx].lowercased()) {
                        stage = parsed
                    }
                }
            case "--mode":
                if idx + 1 < arguments.count {
                    idx += 1
                    threeLane = (arguments[idx].lowercased() != "2lane")
                }
            case "--appearance":
                if idx + 1 < arguments.count {
                    idx += 1
                    let val = arguments[idx].lowercased()
                    if val == "dark" || val == "light" {
                        appearance = val
                    }
                }
            case "--snapshot":
                if idx + 1 < arguments.count {
                    idx += 1
                    snapshotDir = arguments[idx]
                }
            default:
                break
            }
            idx += 1
        }

        if !enabled {
            return .disabled
        }
        return DemoLaunchOptions(
            enabled: true,
            language: language,
            initialStage: stage,
            threeLaneMode: threeLane,
            appearance: appearance,
            pinned: pinned,
            snapshotDir: snapshotDir
        )
    }
}

/// Pure in-memory showcase dataset for `--demo` mode (zero disk/socket/network access, zero personal info).
enum DemoDataProvider {
    static func makeSettings(options: DemoLaunchOptions) -> HUDSettings {
        var s = HUDSettings()
        s.appLanguage = options.language ?? .en
        s.enableDedicatedLane = options.threeLaneMode
        s.dedicatedProxyNames = options.threeLaneMode ? ["Residential-JP"] : []
        let prevLang = L10n.language
        L10n.language = s.appLanguage
        let isZH = L10n.isChinese
        L10n.language = prevLang
        s.dedicatedLaneLabel = options.threeLaneMode
            ? (isZH ? "静态 IP" : "Static JP")
            : ""
        s.enableHighRiskGuard = options.threeLaneMode
        s.enableStaticIPHealthCheck = options.threeLaneMode
        s.enableStaticIPExpiryAlert = options.threeLaneMode
        s.staticIPCycleStartISO = options.threeLaneMode ? AlertGuardEngine.formatISODate(Date().addingTimeInterval(-9 * 86_400)) : ""
        s.hidePillInFullScreen = false
        return s
    }

    static func makeQuota() -> QuotaInfo {
        QuotaInfo(
            profileName: "Cloud",
            activeNode: "🇯🇵 Tokyo IEPL-01",
            uploadBytes: 38 * 1_073_741_824,
            downloadBytes: 256_700_000_000,
            totalBytes: 500 * 1_073_741_824,
            expireDate: Date().addingTimeInterval(24 * 86_400),
            lastSyncDate: Date().addingTimeInterval(-120),
            subscriptionURL: nil,
            syncSourceLabel: L10n.t("Verified", "刚刚对账")
        )
    }

    static func makeProxyNodes() -> ([ProxyNodeItem], [String: Int]) {
        let raw: [(String, ProxyRegion, Int, Bool)] = [
            ("🇯🇵 Tokyo IEPL-01", .jp, 48, true),
            ("🇯🇵 Tokyo IEPL-02", .jp, 54, false),
            ("🇯🇵 Osaka-01", .jp, 69, false),
            ("🇭🇰 Hong Kong-01", .hk, 36, false),
            ("🇸🇬 Singapore-01", .sg, 62, false),
            ("🇺🇸 Silicon Valley-01", .us, 138, false),
            ("🇬🇧 London-01", .uk, 196, false)
        ]
        var delays: [String: Int] = [:]
        let items = raw.map { entry -> ProxyNodeItem in
            delays[entry.0] = entry.2
            return ProxyNodeItem(
                name: entry.0,
                type: "Shadowsocks",
                isCurrent: entry.3,
                region: entry.1,
                isFree: false,
                delayMs: entry.2,
                isTesting: false
            )
        }
        return (items, delays)
    }

    static func makeLaneItems(threeLane: Bool) -> (dedicated: [LaneGroupItem], proxy: [LaneGroupItem], direct: [LaneGroupItem]) {
        let now = Date()
        let dedicated: [LaneGroupItem] = threeLane ? [
            LaneGroupItem(
                id: "dedicated|ChatGPT",
                lane: .dedicated,
                appName: "ChatGPT",
                rawProcess: "ChatGPT",
                sampleProcessPath: "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT",
                inboundName: "tun",
                primaryDomain: "api.openai.com",
                domains: [
                    ConnectionDomainDetail(id: "d1", host: "api.openai.com", ruleSummary: L10n.t("Matched RuleSet (cvh-dedicated) → Residential-JP", "命中 RuleSet (cvh-dedicated) → Residential-JP"), activeCount: 2, recentCount: 1, totalBytes: 11_400_000),
                    ConnectionDomainDetail(id: "d2", host: "chatgpt.com", ruleSummary: L10n.t("Matched DomainSuffix (chatgpt.com) → Residential-JP", "命中 DomainSuffix (chatgpt.com) → Residential-JP"), activeCount: 1, recentCount: 0, totalBytes: 4_120_000)
                ],
                activeCount: 3,
                recentCount: 1,
                totalBytes: 15_520_000,
                lastSeen: now,
                tag: L10n.t("HUD Rule", "HUD 规则"),
                isShortLivedOnly: false,
                isLeak: false,
                isFallback: false,
                isCurrentApp: false,
                isDedicatedListener: false,
                isTunBypassed: false,
                matchedRuleHint: "RuleSet (cvh-dedicated)",
                exitNode: "Residential-JP"
            ),
            LaneGroupItem(
                id: "dedicated|Claude",
                lane: .dedicated,
                appName: "Claude",
                rawProcess: "Claude",
                sampleProcessPath: "/Applications/Claude.app/Contents/MacOS/Claude",
                inboundName: "tun",
                primaryDomain: "api.anthropic.com",
                domains: [
                    ConnectionDomainDetail(id: "d3", host: "api.anthropic.com", ruleSummary: L10n.t("Matched RuleSet (cvh-dedicated) → Residential-JP", "命中 RuleSet (cvh-dedicated) → Residential-JP"), activeCount: 2, recentCount: 0, totalBytes: 8_940_000)
                ],
                activeCount: 2,
                recentCount: 0,
                totalBytes: 8_940_000,
                lastSeen: now,
                tag: L10n.t("Rule Set", "规则集"),
                isShortLivedOnly: false,
                isLeak: false,
                isFallback: false,
                isCurrentApp: false,
                isDedicatedListener: false,
                isTunBypassed: false,
                matchedRuleHint: "RuleSet (cvh-dedicated)",
                exitNode: "Residential-JP"
            )
        ] : []

        let proxy: [LaneGroupItem] = [
            LaneGroupItem(
                id: "proxy|Cursor",
                lane: .proxy,
                appName: "Cursor",
                rawProcess: "Cursor",
                sampleProcessPath: "/Applications/Cursor.app/Contents/MacOS/Cursor",
                inboundName: "tun",
                primaryDomain: "api2.cursor.sh",
                domains: [
                    ConnectionDomainDetail(id: "p1", host: "api2.cursor.sh", ruleSummary: L10n.t("Matched DomainSuffix (cursor.sh) → 🇯🇵 Tokyo IEPL-01", "命中 DomainSuffix (cursor.sh) → 🇯🇵 Tokyo IEPL-01"), activeCount: 4, recentCount: 1, totalBytes: 38_400_000),
                    ConnectionDomainDetail(id: "p2", host: "marketplace.visualstudio.com", ruleSummary: L10n.t("Matched DomainSuffix (visualstudio.com) → 🇯🇵 Tokyo IEPL-01", "命中 DomainSuffix (visualstudio.com) → 🇯🇵 Tokyo IEPL-01"), activeCount: 1, recentCount: 0, totalBytes: 6_250_000)
                ],
                activeCount: 5,
                recentCount: 1,
                totalBytes: 44_650_000,
                lastSeen: now,
                tag: L10n.t("Domain", "域名规则"),
                isShortLivedOnly: false,
                isLeak: false,
                isFallback: false,
                isCurrentApp: true,
                isDedicatedListener: false,
                isTunBypassed: false,
                matchedRuleHint: "DomainSuffix (cursor.sh)",
                exitNode: "🇯🇵 Tokyo IEPL-01"
            ),
            LaneGroupItem(
                id: "proxy|Chrome|github.com",
                lane: .proxy,
                appName: "Chrome · github.com",
                rawProcess: "Google Chrome",
                sampleProcessPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
                inboundName: "tun",
                primaryDomain: "github.com",
                domains: [
                    ConnectionDomainDetail(id: "p3", host: "github.com", ruleSummary: L10n.t("Matched DomainSuffix (github.com) → 🇯🇵 Tokyo IEPL-01", "命中 DomainSuffix (github.com) → 🇯🇵 Tokyo IEPL-01"), activeCount: 3, recentCount: 1, totalBytes: 62_100_000),
                    ConnectionDomainDetail(id: "p4", host: "objects.githubusercontent.com", ruleSummary: L10n.t("Matched DomainSuffix (githubusercontent.com) → 🇯🇵 Tokyo IEPL-01", "命中 DomainSuffix (githubusercontent.com) → 🇯🇵 Tokyo IEPL-01"), activeCount: 1, recentCount: 0, totalBytes: 9_800_000)
                ],
                activeCount: 4,
                recentCount: 1,
                totalBytes: 71_900_000,
                lastSeen: now,
                tag: L10n.t("Domain", "域名规则"),
                isShortLivedOnly: false,
                isLeak: false,
                isFallback: false,
                isCurrentApp: false,
                isDedicatedListener: false,
                isTunBypassed: false,
                matchedRuleHint: "DomainSuffix (github.com)",
                exitNode: "🇯🇵 Tokyo IEPL-01"
            ),
            LaneGroupItem(
                id: "proxy|Spotify",
                lane: .proxy,
                appName: "Spotify",
                rawProcess: "Spotify",
                sampleProcessPath: "/Applications/Spotify.app/Contents/MacOS/Spotify",
                inboundName: "tun",
                primaryDomain: "ap-gew4.spotify.com",
                domains: [
                    ConnectionDomainDetail(id: "p5", host: "ap-gew4.spotify.com", ruleSummary: L10n.t("Matched RuleSet (media) → 🇯🇵 Tokyo IEPL-01", "命中 RuleSet (media) → 🇯🇵 Tokyo IEPL-01"), activeCount: 2, recentCount: 0, totalBytes: 128_400_000)
                ],
                activeCount: 2,
                recentCount: 0,
                totalBytes: 128_400_000,
                lastSeen: now,
                tag: L10n.t("Rule Set", "规则集"),
                isShortLivedOnly: false,
                isLeak: false,
                isFallback: false,
                isCurrentApp: false,
                isDedicatedListener: false,
                isTunBypassed: false,
                matchedRuleHint: "RuleSet (media)",
                exitNode: "🇯🇵 Tokyo IEPL-01"
            )
        ]

        let direct: [LaneGroupItem] = [
            LaneGroupItem(
                id: "direct|Safari|apple.com",
                lane: .direct,
                appName: "Safari · apple.com",
                rawProcess: "Safari",
                sampleProcessPath: "/Applications/Safari.app/Contents/MacOS/Safari",
                inboundName: "tun",
                primaryDomain: "swcdn.apple.com",
                domains: [
                    ConnectionDomainDetail(id: "r1", host: "swcdn.apple.com", ruleSummary: L10n.t("Matched RuleSet (cvh-direct) → DIRECT", "命中 RuleSet (cvh-direct) → DIRECT"), activeCount: 2, recentCount: 0, totalBytes: 24_600_000)
                ],
                activeCount: 2,
                recentCount: 0,
                totalBytes: 24_600_000,
                lastSeen: now,
                tag: L10n.t("HUD Rule", "HUD 规则"),
                isShortLivedOnly: false,
                isLeak: false,
                isFallback: false,
                isCurrentApp: false,
                isDedicatedListener: false,
                isTunBypassed: false,
                matchedRuleHint: "RuleSet (cvh-direct)",
                exitNode: "DIRECT"
            ),
            LaneGroupItem(
                id: "direct|macOS System",
                lane: .direct,
                appName: "macOS System",
                rawProcess: "cloudd",
                sampleProcessPath: "",
                inboundName: "tun",
                primaryDomain: "gateway.icloud.com",
                domains: [
                    ConnectionDomainDetail(id: "r2", host: "gateway.icloud.com", ruleSummary: L10n.t("Matched GeoIP (CN) → DIRECT", "命中 GeoIP (CN) → DIRECT"), activeCount: 2, recentCount: 1, totalBytes: 5_320_000)
                ],
                activeCount: 2,
                recentCount: 1,
                totalBytes: 5_320_000,
                lastSeen: now,
                tag: "GeoIP",
                isShortLivedOnly: false,
                isLeak: false,
                isFallback: false,
                isCurrentApp: false,
                isDedicatedListener: false,
                isTunBypassed: false,
                matchedRuleHint: "GeoIP",
                exitNode: "DIRECT"
            )
        ]

        return (dedicated, proxy, direct)
    }

    static func makeManagedOverrides(threeLane: Bool) -> [RuleOverride] {
        let now = Date()
        var list: [RuleOverride] = []
        if threeLane {
            list.append(RuleOverride(
                id: RuleOverride.canonicalID(matchType: .domain, normalizedValue: "api.openai.com"),
                matchType: .domain,
                value: "api.openai.com",
                displayLabel: "api.openai.com",
                lane: .dedicated,
                createdAt: now,
                updatedAt: now
            ))
        }
        list.append(RuleOverride(
            id: RuleOverride.canonicalID(matchType: .processPathRegex, normalizedValue: "^/applications/cursor\\.app/"),
            matchType: .processPathRegex,
            value: "^/Applications/Cursor\\.app/",
            displayLabel: "Cursor",
            lane: .proxy,
            createdAt: now,
            updatedAt: now
        ))
        list.append(RuleOverride(
            id: RuleOverride.canonicalID(matchType: .domain, normalizedValue: "swcdn.apple.com"),
            matchType: .domain,
            value: "swcdn.apple.com",
            displayLabel: "swcdn.apple.com",
            lane: .direct,
            createdAt: now,
            updatedAt: now
        ))
        return list
    }

    static func makeDemoMihomoRules() -> [MihomoRuleEntry] {
        [
            MihomoRuleEntry(index: 12, type: "DomainSuffix", payload: "openai.com", proxy: "Residential-JP"),
            MihomoRuleEntry(index: 18, type: "DomainSuffix", payload: "anthropic.com", proxy: "Residential-JP"),
            MihomoRuleEntry(index: 141, type: "DomainSuffix", payload: "perplexity.ai", proxy: "Proxy"),
            MihomoRuleEntry(index: 188, type: "DomainSuffix", payload: "github.com", proxy: "Proxy"),
            MihomoRuleEntry(index: 420, type: "DomainSuffix", payload: "apple.com", proxy: "DIRECT"),
            MihomoRuleEntry(index: 999, type: "Match", payload: "", proxy: "Proxy")
        ]
    }

    static func makeDemoProxiesMap() -> [String: MihomoProxyEntry] {
        [
            "Proxy": MihomoProxyEntry(
                name: "Proxy",
                type: "Selector",
                now: "🇯🇵 Tokyo IEPL-01",
                all: [
                    "🇯🇵 Tokyo IEPL-01", "🇯🇵 Tokyo IEPL-02", "🇯🇵 Osaka-01",
                    "🇭🇰 Hong Kong-01", "🇸🇬 Singapore-01", "🇺🇸 Silicon Valley-01", "🇬🇧 London-01"
                ]
            ),
            "Residential-JP": MihomoProxyEntry(name: "Residential-JP", type: "SOCKS5")
        ]
    }
}

/// Offscreen 2x Retina renderer for generating clean, privacy-safe product screenshots from live SwiftUI views.
@MainActor
enum DemoSnapshotRenderer {
    static func renderSuite(to dirPath: String, options: DemoLaunchOptions) throws {
        let outDir = URL(fileURLWithPath: dirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let isDark = (options.appearance != "light")
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        let store = TrafficMonitorStore(demoOptions: options)
        let langTag = L10n.isChinese ? "zh" : "en"
        let themeTag = isDark ? "dark" : "light"
        let handleState = EdgeHandleState()
        handleState.isChinese = L10n.isChinese
        let gb = store.quota.remainingGB
        handleState.quotaShortText = gb >= 100 ? "\(Int(round(gb)))G" : String(format: "%.1fG", gb)
        handleState.alertMode = .none

        let pillShell = GlassSnapshotShell(isDark: isDark, cornerRadius: 15, padding: 14) {
            MicroPillBadgeView(state: handleState)
        }
        try capture(
            view: pillShell,
            size: NSSize(width: 112, height: 58),
            appearance: appearance,
            to: outDir.appendingPathComponent("pill-\(langTag)-\(themeTag).png")
        )

        let peekShell = GlassSnapshotShell(isDark: isDark, cornerRadius: 18, padding: 18) {
            PeekSummaryCardView(store: store, onExpandAll: {}, onExpandLane: { _ in }, onQuit: {})
        }
        try capture(
            view: peekShell,
            size: NSSize(width: 332, height: 194),
            appearance: appearance,
            to: outDir.appendingPathComponent("peek-\(langTag)-\(themeTag).png")
        )

        let stages: [(name: String, tab: Int, search: String, nodePicker: Bool)] = [
            ("drawer", 0, "", false),
            ("nodes", 0, "", true),
            ("sim", 0, "api.perplexity.ai", false),
            ("rules", 1, "", false)
        ]
        for s in stages {
            let drawerShell = GlassSnapshotShell(isDark: isDark, cornerRadius: 22, padding: 20) {
                MainDrawerView(
                    store: store,
                    isPinned: .constant(true),
                    laneFilter: .constant(nil),
                    initialTab: s.tab,
                    initialSearchText: s.search,
                    initialNodePickerExpanded: s.nodePicker,
                    onCollapse: {},
                    onQuit: {}
                )
            }
            try capture(
                view: drawerShell,
                size: NSSize(width: 456, height: 672),
                appearance: appearance,
                to: outDir.appendingPathComponent("\(s.name)-\(langTag)-\(themeTag).png")
            )
        }
    }

    private static func capture<V: View>(
        view: V,
        size: NSSize,
        appearance: NSAppearance?,
        to url: URL
    ) throws {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = appearance

        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = appearance
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        hosting.layoutSubtreeIfNeeded()

        let scale = 2
        let pixW = Int(size.width) * scale
        let pixH = Int(size.height) * scale
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixW,
            pixelsHigh: pixH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "DemoSnapshotRenderer", code: 1)
        }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "DemoSnapshotRenderer", code: 2)
        }
        try png.write(to: url, options: .atomic)
        window.orderOut(nil)
    }
}

private struct GlassSnapshotShell<Content: View>: View {
    let isDark: Bool
    let cornerRadius: CGFloat
    let padding: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            content()
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: isDark
                                    ? [Color(red: 0.11, green: 0.13, blue: 0.18).opacity(0.95), Color(red: 0.08, green: 0.10, blue: 0.14).opacity(0.96)]
                                    : [Color(red: 0.98, green: 0.985, blue: 1.0).opacity(0.96), Color(red: 0.94, green: 0.955, blue: 0.985).opacity(0.96)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: isDark
                                    ? [Color.white.opacity(0.22), Color.white.opacity(0.06)]
                                    : [Color.white.opacity(0.95), Color.black.opacity(0.09)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
                .shadow(color: Color.black.opacity(isDark ? 0.55 : 0.18), radius: 14, x: 0, y: 8)
        }
        .padding(padding)
        .background(Color.clear)
    }
}
