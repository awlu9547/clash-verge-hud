import SwiftUI
import AppKit

struct MainDrawerView: View {
    @ObservedObject var store: TrafficMonitorStore
    @Binding var isPinned: Bool
    @Binding var laneFilter: RouteLane?
    let onCollapse: () -> Void
    let onQuit: () -> Void

    @State private var selectedTab: Int
    @State private var expandedLanes: Set<RouteLane> = []
    @State private var searchText: String
    @State private var expandedDetailIDs: Set<String> = []
    @State private var openRerouteID: String? = nil
    @State private var rerouteScopeByID: [String: RerouteScope] = [:]
    @State private var rerouteHostByID: [String: String] = [:]
    @State private var confirmingMount: Bool = false
    @State private var confirmingRulesMount: Bool = false
    @State private var confirmingRestore: Bool = false
    @State private var isNodePickerExpanded: Bool
    @State private var selectedNodeRegion: ProxyRegion? = nil
    @State private var newGuardKeyword: String = ""
    @State private var staticIPStartDraft: String = ""
    @State private var dedicatedLabelDraft: String = ""
    @State private var expectedExitIPDraft: String = ""
    @State private var exitProbeProxyDraft: String = ""
    @State private var customSocketDraft: String = ""

    init(
        store: TrafficMonitorStore,
        isPinned: Binding<Bool>,
        laneFilter: Binding<RouteLane?>,
        initialTab: Int = 0,
        initialSearchText: String = "",
        initialNodePickerExpanded: Bool = false,
        onCollapse: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.store = store
        self._isPinned = isPinned
        self._laneFilter = laneFilter
        self._selectedTab = State(initialValue: initialTab)
        self._searchText = State(initialValue: initialSearchText)
        self._isNodePickerExpanded = State(initialValue: initialNodePickerExpanded)
        self.onCollapse = onCollapse
        self.onQuit = onQuit
    }

    // Apple HIG System Dynamic Colors
    private let dedicatedColor = Color.indigo
    private let proxyColor = Color.blue
    private let directColor = Color.green
    private let alertRed = Color.red
    private let alertOrange = Color.orange

    private var cardSurface: Color { Color(nsColor: .controlBackgroundColor).opacity(0.62) }
    private var controlSurface: Color { Color(nsColor: .controlBackgroundColor).opacity(0.72) }
    private var fieldSurface: Color { Color(nsColor: .controlBackgroundColor).opacity(0.55) }
    private var hairlineBorder: Color { Color(nsColor: .separatorColor).opacity(0.45) }

    private var hasCustomizedAlertThresholds: Bool {
        let d = HUDSettings()
        let s = store.settings
        return s.enableQuotaAlert != d.enableQuotaAlert
            || s.lowQuotaPercentThreshold != d.lowQuotaPercentThreshold
            || s.lowQuotaGBThreshold != d.lowQuotaGBThreshold
            || s.expiryWarningDays != d.expiryWarningDays
            || s.enableSpikeAlert != d.enableSpikeAlert
            || s.spikeThresholdMB != d.spikeThresholdMB
    }

    private var isQuotaWarning: Bool {
        store.hasAmberWarning
    }

    private var quotaBarColor: Color {
        if store.quotaGuardStatus.isLowQuota { return alertRed }
        if store.quotaGuardStatus.isExpiringSoon || (store.quota.totalBytes > 0 && store.quota.remainingRatio < 0.25) { return alertOrange }
        return proxyColor
    }

    var body: some View {
        let _ = store.settings.appLanguage
        VStack(spacing: 0) {
            headerSection
            Divider().opacity(0.35)

            if let leak = store.activeLeakItem {
                leakAlertBanner(leak)
                Divider().opacity(0.25)
            } else if let failedLabel = store.persistentAutoHealFailureLabel {
                persistentAutoHealFailureBanner(failedLabel)
                Divider().opacity(0.25)
            } else if store.settings.enableDedicatedLane && store.settings.enableExitIPDriftCheck && store.isExitIPDrifted {
                exitIPDriftBanner
                Divider().opacity(0.25)
            } else if store.isGuardDegraded {
                guardDegradedBanner
                Divider().opacity(0.25)
            } else if store.settings.enableDedicatedLane && store.isStaticIPUnhealthy {
                staticIPUnhealthyBanner
                Divider().opacity(0.25)
            } else if let spike = store.activeSpikeBanner {
                spikeAlertBanner(spike)
                Divider().opacity(0.25)
            } else if let quotaWarning = store.activeQuotaWarningText {
                quotaAlertBanner(quotaWarning)
                Divider().opacity(0.25)
            }

            if store.mountStatus != .ready && store.isConnected && selectedTab != 2 {
                mountStatusBanner
                Divider().opacity(0.25)
            }

            toolbarSection
            Divider().opacity(0.25)

            if !store.isConnected, let err = store.lastPollError, selectedTab != 2 {
                disconnectedState(err)
            } else if selectedTab == 0 {
                liveLanesScrollView
            } else if selectedTab == 1 {
                rulesTabScrollView
            } else {
                settingsTabScrollView
            }

            if let toast = store.feedbackToast {
                Divider().opacity(0.25)
                feedbackToastBar(toast)
            }

            Divider().opacity(0.28)
            footerBar
        }
        .frame(width: 416, height: 632)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.08))
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 8, height: 8)

                Text(store.proxyLaneShortName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if store.quota.totalBytes > 0 {
                    Text(L10n.t(
                        String(format: "%.1f GB", store.quota.remainingGB),
                        String(format: "剩 %.1f GB", store.quota.remainingGB)
                    ))
                    .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(2)

                    Text(String(format: "/ %.1f GB", store.quota.totalGB))
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(1)
                } else {
                    Text(store.isConnected ? store.quota.activeNode : L10n.t("Disconnected", "未连接"))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if store.quota.subscriptionURL != nil {
                    Button {
                        store.refreshQuotaFromSubscriptionHeader()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .rotationEffect(.degrees(store.isRefreshingQuota ? 360 : 0))
                            .animation(
                                store.isRefreshingQuota ? .linear(duration: 0.7).repeatForever(autoreverses: false) : .default,
                                value: store.isRefreshingQuota
                            )
                    }
                    .buttonStyle(AppleSurfacePillButton(surface: controlSurface, border: hairlineBorder))
                    .help(L10n.t("Refresh subscription quota (HEAD request)", "刷新订阅精确余量（HEAD 请求，不断网）"))
                }

                Button {
                    isPinned.toggle()
                } label: {
                    Image(systemName: isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isPinned ? Color.accentColor : Color.primary)
                }
                .buttonStyle(AppleSurfacePillButton(surface: controlSurface, border: hairlineBorder))
                .help(isPinned
                      ? L10n.t("Pinned (auto-collapse paused)", "已钉住（暂停自动收起）")
                      : L10n.t("Pin drawer open", "钉住面板（暂停鼠标移开自动收起）"))

                Button(L10n.t("Hide", "收起")) {
                    onCollapse()
                }
                .buttonStyle(AppleSurfacePillButton(surface: controlSurface, border: hairlineBorder))
                .help(L10n.t("Collapse to edge pill (⌥⇧G or Esc)", "收起到屏幕边缘小胶囊（快捷键 ⌥⇧G 或 Esc）"))
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(nsColor: .separatorColor).opacity(0.38))
                    Capsule()
                        .fill(quotaBarColor)
                        .frame(width: max(6, geo.size.width * min(1, max(0, store.quota.totalBytes > 0 ? store.quota.remainingRatio : (store.isConnected ? 1.0 : 0.0)))))
                }
            }
            .frame(height: 5)

            HStack(spacing: 6) {
                Text(metaSummaryText)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 8)

                HStack(spacing: 9) {
                    Text("↑ \(formatSpeed(store.uploadSpeedBps))")
                    Text("↓ \(formatSpeed(store.downloadSpeedBps))")
                }
                .font(.system(size: 11, weight: .medium, design: .monospaced).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 11)
    }

    private var statusDotColor: Color {
        if store.currentHandleAlertMode.isCritical { return alertRed }
        if !store.isConnected { return .secondary }
        if isQuotaWarning { return alertOrange }
        return directColor
    }

    private var metaSummaryText: String {
        guard store.quota.totalBytes > 0 else {
            return store.mainSelectorGroupName.isEmpty ? "Clash Verge Rev" : store.mainSelectorGroupName
        }
        let pct = Int(round(store.quota.remainingRatio * 100))
        var parts = ["\(pct)%"]
        if let exp = store.quota.expireDate {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            parts.append(L10n.t("Exp \(df.string(from: exp))", "到期 \(df.string(from: exp))"))
        }
        if let synced = store.quota.lastSyncDate {
            let mins = max(0, Int(Date().timeIntervalSince(synced) / 60))
            parts.append(
                mins == 0
                    ? L10n.t("Just synced", "刚刚对账")
                    : (mins < 60
                        ? L10n.t("\(mins)m ago", "\(mins)分前对账")
                        : L10n.t("\(mins / 60)h ago", "\(mins / 60)小时前对账"))
            )
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Alert Banners

    private func leakAlertBanner(_ leak: LaneGroupItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 16))
                .foregroundStyle(alertRed)

            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("AI Route Leak Alert", "高危 AI 走偏告警"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(L10n.t(
                    "\(leak.appName) via \(leak.exitNode), bypassing \(store.dedicatedLaneDisplayName)",
                    "\(leak.appName) 走了 \(leak.exitNode)，未进\(store.dedicatedLaneDisplayName)"
                ))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(L10n.t("Pull Back", "拉回专属")) {
                let scope = store.recommendedLeakRerouteScope(for: leak)
                store.applyReroute(item: leak, targetLane: .dedicated, scope: scope)
            }
            .disabled(store.isApplyingRuleChange)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(alertRed)
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 9)
        .background(alertRed.opacity(0.12))
    }

    private func persistentAutoHealFailureBanner(_ label: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(alertRed)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(L10n.t("AI Auto-Heal Exhausted", "高危 AI 连续自动拉回失败"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(L10n.t("\(label) still leaked after 3 retries — inspect rules", "\(label) 重试 3 次仍走偏，请检查分流规则"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(L10n.t("Rules", "查规则")) {
                selectedTab = 1
            }
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 8.5)
            .padding(.vertical, 4.5)
            .background(alertRed)
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 8.5)
        .background(alertRed.opacity(0.12))
    }

    private var exitIPDriftBanner: some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(alertRed)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(L10n.t("\(store.dedicatedLaneDisplayName) Exit IP Drifted", "\(store.dedicatedLaneDisplayName)出口 IP 发生漂移"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(L10n.t(
                    "Got \(store.detectedDedicatedExitIP ?? "?") (expected \(store.settings.expectedDedicatedExitIP))\(store.settings.strictKillUnresolvedLeaks ? " · Auto-blocking" : "")",
                    "实测 \(store.detectedDedicatedExitIP ?? "?")（期望 \(store.settings.expectedDedicatedExitIP)）\(store.settings.strictKillUnresolvedLeaks ? " · 已自动断流" : "")"
                ))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(store.isProbingExitIP ? "…" : L10n.t("Recheck", "立即重测")) {
                store.recheckExitIPNow()
            }
            .disabled(store.isProbingExitIP)
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 8.5)
            .padding(.vertical, 4.5)
            .background(alertRed)
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 8.5)
        .background(alertRed.opacity(0.12))
    }

    private var guardDegradedBanner: some View {
        HStack(spacing: 9) {
            Image(systemName: "shield.slash.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(alertRed)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(L10n.t("AI Guard Degraded", "高危守卫已降级"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(store.guardDegradedSummaryText ?? L10n.t("Guard inactive", "守卫未处于就绪状态"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if !store.isConnected {
                Button(L10n.t("Launch", "启动 Clash")) {
                    store.launchClashVergeApp()
                }
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 8.5)
                .padding(.vertical, 4.5)
                .background(alertRed)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                .buttonStyle(.plain)
            } else {
                Button(L10n.t("Check", "检测")) {
                    store.refreshMountStatusAsync()
                }
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 8.5)
                .padding(.vertical, 4.5)
                .background(alertRed)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 8.5)
        .background(alertRed.opacity(0.12))
    }

    private var staticIPUnhealthyBanner: some View {
        HStack(spacing: 9) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(alertRed)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(L10n.t("\(store.dedicatedLaneDisplayName) Unreachable", "\(store.dedicatedLaneDisplayName)连通异常"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(L10n.t("Timed out twice in a row — try switching relay", "连续 2 次检测超时，可尝试切最快中转节点"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(store.isAutoSelectingFastestNode ? L10n.t("Testing…", "测速中…") : L10n.t("Fastest", "换最快中转")) {
                store.switchToFastestNode()
            }
            .disabled(store.isAutoSelectingFastestNode || store.isSwitchingProxyNode || !store.isConnected)
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 8.5)
            .padding(.vertical, 4.5)
            .background(alertRed)
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .buttonStyle(.plain)

            Button(store.isProbingStaticIPHealth ? "…" : L10n.t("Retry", "重测")) {
                store.recheckStaticIPHealthNow()
            }
            .disabled(store.isProbingStaticIPHealth || !store.isConnected)
            .font(.system(size: 10.5))
            .buttonStyle(FooterGhostButton(tint: .secondary, surface: controlSurface, border: hairlineBorder))
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 8.5)
        .background(alertRed.opacity(0.11))
    }

    private func spikeAlertBanner(_ spike: (appName: String, bytes: Int64)) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "flame.fill")
                .font(.system(size: 14))
                .foregroundStyle(alertOrange)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(L10n.t("5-Min Proxy Traffic Spike", "5 分钟代理流量暴增提醒"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(L10n.t(
                    "\(spike.appName) consumed \(formatBytes(spike.bytes)) in 5 min",
                    "\(spike.appName) 近 5 分钟已走代理 \(formatBytes(spike.bytes))"
                ))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(L10n.t("Locate", "定位")) {
                selectedTab = 0
                laneFilter = nil
                searchText = spike.appName
            }
            .font(.system(size: 10.5, weight: .semibold))
            .buttonStyle(AppleSurfacePillButton(surface: controlSurface, border: hairlineBorder))
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 8)
        .background(alertOrange.opacity(0.11))
    }

    private func quotaAlertBanner(_ warningText: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12.5))
                .foregroundStyle(alertOrange)
            Text(warningText)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(L10n.t("Sync", "对账")) {
                store.refreshQuotaFromSubscriptionHeader()
            }
            .font(.system(size: 10.5, weight: .medium))
            .buttonStyle(FooterGhostButton(tint: alertOrange, surface: controlSurface, border: hairlineBorder))
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 7)
        .background(alertOrange.opacity(0.09))
    }

    // MARK: - One-Time Mount Onboarding Banner

    private var mountStatusBanner: some View {
        VStack(alignment: .leading, spacing: 7) {
            if store.mountStatus == .notMounted {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(proxyColor)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(L10n.t("Enable One-Click Hot Rerouting", "启用一键热改分流"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(store.activeScriptIsGlobalFallback
                             ? L10n.t(
                                "Mounts loopback rule-providers into Clash Verge global Script.js (auto-backed up, reversible).",
                                "将向 Clash Verge 全局 Script.js 一次性挂载本机规则集（先备份原件，随时一键还原）"
                             )
                             : L10n.t(
                                "Mounts loopback rule-providers into your Clash enhance script (auto-backed up, reversible).",
                                "需向 Clash 增强脚本一次性挂载本机规则集（先备份原件，可随时一键还原）"
                             ))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    if !confirmingMount {
                        Button(L10n.t("Enable", "启用")) {
                            confirmingMount = true
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(proxyColor)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .buttonStyle(.plain)
                    }
                }

                if confirmingMount {
                    HStack(spacing: 6) {
                        Text(L10n.t("Backs up script and validates JS before writing:", "将自动备份原脚本并做 JS 校验后写入："))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.t("Cancel", "取消")) {
                            confirmingMount = false
                        }
                        .font(.system(size: 10.5))
                        .buttonStyle(FooterGhostButton(tint: .secondary, surface: controlSurface, border: hairlineBorder))

                        Button(store.isApplyingRuleChange ? L10n.t("Mounting…", "挂载中…") : L10n.t("Confirm", "确认挂载")) {
                            confirmingMount = false
                            store.enableOneClickReroute()
                        }
                        .disabled(store.isApplyingRuleChange)
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(proxyColor)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .buttonStyle(.plain)
                    }
                }
            } else if store.mountStatus == .mountedPendingReload {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(alertOrange)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(L10n.t("Final step: Reload profile once in Clash Verge", "还差最后一步：去 Clash Verge 点一下「刷新」"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(L10n.t("Script mounted safely. Reload once to activate millisecond hot-rerouting forever.", "增强脚本已备份并挂载，只需在 Clash Verge 刷新当前配置一次，之后永久毫秒热生效"))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    Button(L10n.t("Check", "检测")) {
                        store.refreshMountStatusAsync()
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .buttonStyle(AppleSurfacePillButton(surface: controlSurface, border: hairlineBorder))
                }
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 8.5)
        .background((store.mountStatus == .mountedPendingReload ? alertOrange : proxyColor).opacity(0.09))
    }

    // MARK: - Toolbar

    private var toolbarSection: some View {
        HStack(spacing: 8) {
            Picker("", selection: $selectedTab) {
                Text(L10n.t("Live", "实时")).tag(0)
                Text(L10n.t("Rules (\(store.totalRulesCount))", "规则 (\(store.totalRulesCount))")).tag(1)
                Text(L10n.t("Settings", "设置")).tag(2)
            }
            .pickerStyle(.segmented)
            .frame(width: 204)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(L10n.t("Filter or test domain…", "搜软件或输入域名试算…"), text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .onSubmit {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                    }
                    .onChange(of: searchText) { _, next in
                        if !next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selectedTab == 2 {
                            selectedTab = 0
                        }
                    }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        NSApp.keyWindow?.makeFirstResponder(nil)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(fieldSurface)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 9)
    }

    // MARK: - Tab 0: Live Lanes

    private var liveLanesScrollView: some View {
        let filteredDedicated = filterItems(store.dedicatedItems)
        let filteredProxy = filterItems(store.proxyItems)
        let filteredDirect = filterItems(store.directItems)
        let simulation = shouldShowRouteSimulator(
            filteredDedicated: filteredDedicated,
            filteredProxy: filteredProxy,
            filteredDirect: filteredDirect
        ) ? store.simulateRoute(for: searchText) : nil

        return VStack(spacing: 0) {
            laneQuickFilterBar
            Divider().opacity(0.2)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let simulation {
                        routeSimulationCard(simulation)
                    }

                    if store.settings.enableDedicatedLane && (laneFilter == nil || laneFilter == .dedicated) {
                        laneSection(
                            lane: .dedicated,
                            symbol: "shield.lefthalf.filled",
                            title: store.dedicatedLaneDisplayName,
                            subtitle: dedicatedLaneSubtitle,
                            accent: dedicatedColor,
                            items: filteredDedicated
                        )
                    }

                    if laneFilter == nil || laneFilter == .proxy {
                        laneSection(
                            lane: .proxy,
                            symbol: "globe.asia.australia.fill",
                            title: "\(store.proxyLaneShortName) · \(store.quota.activeNode)",
                            subtitle: store.innerFilteredCount > 0
                                ? L10n.t("\(store.innerFilteredCount) relays", "已隐去 \(store.innerFilteredCount) 条中转")
                                : L10n.t("Tap to switch", "点击节点可快切/测速"),
                            accent: proxyColor,
                            items: filteredProxy
                        )
                    }

                    if laneFilter == nil || laneFilter == .direct {
                        laneSection(
                            lane: .direct,
                            symbol: "bolt.horizontal.fill",
                            title: L10n.t("Direct", "直连"),
                            subtitle: L10n.t("Direct + bypass", "低延迟直连 + 绕过规则"),
                            accent: directColor,
                            items: filteredDirect
                        )

                        if !store.bypassSummary.tunExcludedCIDRs.isEmpty || !store.bypassSummary.systemBypassDomains.isEmpty {
                            bypassInfoBox
                        }
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 11)
            }
        }
        .onChange(of: store.settings.enableDedicatedLane) { _, enabled in
            if !enabled && laneFilter == .dedicated {
                laneFilter = nil
            }
        }
    }

    private var dedicatedLaneSubtitle: String {
        if let st = store.quotaGuardStatus.staticIPStatus, store.settings.enableStaticIPExpiryAlert {
            if st.isExpired {
                return L10n.t("Expired (\(st.endDateShortText)) · Renew", "已到期(\(st.endDateShortText)) · 请续费")
            }
            if st.isWarningSoon {
                return L10n.t("\(st.daysRemaining)d left (\(st.endDateShortText))", "剩 \(st.daysRemaining) 天到期(\(st.endDateShortText)) · 请续费")
            }
            let udp = store.settings.dedicatedBlockUDP ? L10n.t(" · No UDP", " · 禁 UDP") : ""
            return L10n.t("\(st.daysRemaining)d left\(udp)", "剩 \(st.daysRemaining) 天(\(st.endDateShortText)到期)\(udp)")
        }
        return store.settings.dedicatedBlockUDP
            ? L10n.t("Dedicated exit · No UDP", "专属固定出口 · 自动禁 UDP")
            : L10n.t("Dedicated exit", "专属固定出口")
    }

    private func shouldShowRouteSimulator(
        filteredDedicated: [LaneGroupItem],
        filteredProxy: [LaneGroupItem],
        filteredDirect: [LaneGroupItem]
    ) -> Bool {
        guard let host = RouteSimulator.extractQueryableHost(from: searchText) else { return false }
        let allMatched = filteredDedicated + filteredProxy + filteredDirect
        if allMatched.isEmpty { return true }
        let hasExactLiveHost = allMatched.contains { item in
            item.primaryDomain.caseInsensitiveCompare(host) == .orderedSame
                || item.domains.contains(where: { $0.host.caseInsensitiveCompare(host) == .orderedSame })
        }
        return !hasExactLiveHost
    }

    private var laneQuickFilterBar: some View {
        HStack(spacing: 6) {
            quickFilterChip(title: L10n.t("All", "全部"), symbol: nil, accent: .primary, count: nil, active: laneFilter == nil) {
                laneFilter = nil
            }
            if store.settings.enableDedicatedLane {
                quickFilterChip(title: store.dedicatedLaneDisplayName, symbol: "shield.lefthalf.filled", accent: dedicatedColor, count: store.dedicatedItems.count, active: laneFilter == .dedicated) {
                    laneFilter = (laneFilter == .dedicated ? nil : .dedicated)
                }
            }
            quickFilterChip(title: store.proxyLaneShortName, symbol: "globe.asia.australia.fill", accent: proxyColor, count: store.proxyItems.count, active: laneFilter == .proxy) {
                laneFilter = (laneFilter == .proxy ? nil : .proxy)
            }
            quickFilterChip(title: L10n.t("Direct", "直连"), symbol: "bolt.horizontal.fill", accent: directColor, count: store.directItems.count, active: laneFilter == .direct) {
                laneFilter = (laneFilter == .direct ? nil : .direct)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 7)
    }

    private func quickFilterChip(title: String, symbol: String?, accent: Color, count: Int?, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accent)
                }
                Text(title)
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let count {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8.5)
            .padding(.vertical, 4)
            .background(active ? Color.accentColor.opacity(0.16) : cardSurface)
            .overlay(
                Capsule().stroke(active ? Color.accentColor.opacity(0.45) : hairlineBorder, lineWidth: 0.5)
            )
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func filterItems(_ items: [LaneGroupItem]) -> [LaneGroupItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return items }
        let normalizedHost = RouteSimulator.extractQueryableHost(from: searchText)
        return items.filter { item in
            let matchesRaw = item.appName.lowercased().contains(q)
                || item.primaryDomain.lowercased().contains(q)
                || item.domains.contains(where: { $0.host.lowercased().contains(q) })
                || item.matchedRuleHint.lowercased().contains(q)
            if matchesRaw { return true }
            if let host = normalizedHost {
                return item.primaryDomain.lowercased().contains(host)
                    || item.domains.contains(where: { $0.host.lowercased().contains(host) })
            }
            return false
        }
    }

    private func laneSection(lane: RouteLane, symbol: String, title: String, subtitle: String, accent: Color, items: [LaneGroupItem]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accent)

                if lane == .proxy {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            isNodePickerExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if let ms = store.currentActiveNodeDelayMs {
                                Text("\(ms)ms")
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced).monospacedDigit())
                                    .foregroundStyle(delayColor(ms))
                            }
                            Image(systemName: isNodePickerExpanded ? "chevron.up.circle.fill" : "chevron.down.circle")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(proxyColor)
                        }
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(isNodePickerExpanded ? proxyColor.opacity(0.15) : controlSurface.opacity(0.85))
                        .overlay(
                            Capsule().stroke(isNodePickerExpanded ? proxyColor.opacity(0.45) : hairlineBorder, lineWidth: 0.5)
                        )
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("Switch proxy nodes and benchmark latency", "点击切换代理节点与并发测速"))
                } else {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if lane == .dedicated {
                        laneLatencyBadge(
                            ms: store.staticIPLatencyMs,
                            isUnreachable: store.isStaticIPUnhealthy,
                            isProbing: store.isProbingStaticIPHealth,
                            color: delayColor,
                            helpText: L10n.t("Click to re-check dedicated exit latency", "点击立即重测专属出口延迟"),
                            action: { store.recheckStaticIPHealthNow() }
                        )
                    } else if lane == .direct {
                        laneLatencyBadge(
                            ms: store.directLatencyMs,
                            isUnreachable: store.isDirectUnreachable,
                            isProbing: store.isProbingDirectLatency,
                            color: directDelayColor,
                            helpText: L10n.t("Click to re-check direct domestic latency", "点击立即重测国内直连延迟"),
                            action: { store.probeDirectLatencyNow() }
                        )
                    }
                }

                Text("\(items.count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(cardSurface)
                    .clipShape(Capsule())
                Spacer(minLength: 4)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)

            if lane == .proxy && isNodePickerExpanded {
                proxyNodePickerCard
            }

            if items.isEmpty {
                Text(searchText.isEmpty
                     ? L10n.t("No traffic in the last 10 minutes", "最近 10 分钟暂无流量经过此泳道")
                     : L10n.t("No matching connections", "无匹配记录"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
            } else {
                let showAll = !searchText.isEmpty || laneFilter != nil || expandedLanes.contains(lane)
                let visibleLimit = 4
                let slice = showAll ? items : Array(items.prefix(visibleLimit))

                ForEach(slice) { item in
                    connectionRow(item, laneAccent: accent)
                }

                if items.count > visibleLimit && searchText.isEmpty && laneFilter == nil {
                    Button {
                        if expandedLanes.contains(lane) { expandedLanes.remove(lane) }
                        else { expandedLanes.insert(lane) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: expandedLanes.contains(lane) ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(expandedLanes.contains(lane)
                                 ? L10n.t("Show fewer", "收起次要项")
                                 : L10n.t("Show \(items.count - visibleLimit) more (background & recent)", "展开其余 \(items.count - visibleLimit) 项（含后台服务/历史短连接）"))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(cardSurface.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func connectionRow(_ item: LaneGroupItem, laneAccent: Color) -> some View {
        let isDetailOpen = expandedDetailIDs.contains(item.id)
        let isRerouteOpen = openRerouteID == item.id
        let defaultScope: RerouteScope = item.isLeak ? store.recommendedLeakRerouteScope(for: item) : .domain
        let scope = rerouteScopeByID[item.id] ?? defaultScope
        let selectedHost = rerouteHostByID[item.id] ?? item.primaryDomain
        let boundaryMsg = store.rerouteBoundaryMessage(for: item)

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                appIconView(for: item, accent: laneAccent)

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 5) {
                        Text(item.appName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if item.isCurrentApp {
                            Text(L10n.t("Active", "刚在用"))
                                .font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.16))
                                .foregroundStyle(Color.accentColor)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .fixedSize(horizontal: true, vertical: false)
                        }

                        Text(item.tag)
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(tagBackground(item))
                            .foregroundStyle(tagForeground(item))
                            .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    HStack(spacing: 4) {
                        Image(systemName: isDetailOpen ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.tertiary)
                        Text(item.domains.count > 1
                             ? L10n.t(
                                "\(item.primaryDomain) +\(item.domains.count - 1) \(item.domains.count == 2 ? "host" : "hosts")",
                                "\(item.primaryDomain) 等 \(item.domains.count) 个地址"
                             )
                             : item.primaryDomain)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if isDetailOpen { expandedDetailIDs.remove(item.id) }
                    else { expandedDetailIDs.insert(item.id) }
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(formatBytes(item.totalBytes))
                        .font(.system(size: 10.5, design: .monospaced).monospacedDigit())
                        .foregroundStyle(.secondary)
                    if item.activeCount > 0 {
                        Text(L10n.t("\(item.activeCount) live", "\(item.activeCount) 活跃"))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

                Button(item.isLeak ? L10n.t("Fix", "拉回") : L10n.t("Route", "改分流")) {
                    openRerouteID = (isRerouteOpen ? nil : item.id)
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8.5)
                .padding(.vertical, 4.5)
                .background(item.isLeak ? alertRed : controlSurface)
                .foregroundStyle(item.isLeak ? Color.white : Color.primary)
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(item.isLeak ? Color.clear : hairlineBorder, lineWidth: 0.5)
                )
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .buttonStyle(.plain)
            }

            if isDetailOpen {
                VStack(alignment: .leading, spacing: 4) {
                    Divider().opacity(0.3)
                    ForEach(item.domains.prefix(8)) { d in
                        VStack(alignment: .leading, spacing: 1) {
                            HStack {
                                Text(d.host)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Text(d.activeCount > 0 ? L10n.t("\(d.activeCount) live", "\(d.activeCount) 活跃") : L10n.t("Recent", "最近连接"))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            Text(d.ruleSummary)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.top, 2)
            }

            if isRerouteOpen {
                VStack(alignment: .leading, spacing: 6) {
                    Divider().opacity(0.3)

                    if let boundaryMsg {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "info.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(alertOrange)
                            Text(boundaryMsg)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(alertOrange.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    } else {
                        HStack(spacing: 6) {
                            Text(L10n.t("Scope", "范围"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            scopePill(L10n.t("Host only", "仅此地址"), active: scope == .domain) { rerouteScopeByID[item.id] = .domain }
                            scopePill(L10n.t("Whole app", "整个软件"), active: scope == .app) { rerouteScopeByID[item.id] = .app }
                            Spacer()
                            if scope == .domain && item.domains.count > 1 {
                                Menu {
                                    ForEach(item.domains.prefix(12)) { d in
                                        Button(d.host) {
                                            rerouteHostByID[item.id] = d.host
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 3) {
                                        Text(selectedHost)
                                            .font(.system(size: 10, design: .monospaced))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.system(size: 8))
                                    }
                                    .foregroundStyle(Color.accentColor)
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                            } else {
                                Text(scope == .domain ? selectedHost : (item.appName.components(separatedBy: " · ").first ?? item.appName))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }

                        HStack(spacing: 6) {
                            if store.settings.enableDedicatedLane {
                                lanePickButton(store.dedicatedLaneDisplayName, symbol: "shield.lefthalf.filled", color: dedicatedColor, current: item.lane == .dedicated, disabled: store.isApplyingRuleChange || store.mountStatus != .ready) {
                                    openRerouteID = nil
                                    store.applyReroute(item: item, targetLane: .dedicated, scope: scope, customHost: selectedHost)
                                }
                            }
                            lanePickButton(store.proxyLaneShortName, symbol: "globe.asia.australia.fill", color: proxyColor, current: item.lane == .proxy, disabled: store.isApplyingRuleChange || store.mountStatus != .ready) {
                                openRerouteID = nil
                                store.applyReroute(item: item, targetLane: .proxy, scope: scope, customHost: selectedHost)
                            }
                            lanePickButton(L10n.t("Direct", "直连"), symbol: "bolt.horizontal.fill", color: directColor, current: item.lane == .direct, disabled: store.isApplyingRuleChange || store.mountStatus != .ready) {
                                openRerouteID = nil
                                store.applyReroute(item: item, targetLane: .direct, scope: scope, customHost: selectedHost)
                            }
                        }

                        if store.mountStatus != .ready {
                            Text(L10n.t("Click Enable above and reload Clash Verge once to activate instant hot-rerouting.", "请先在上方点击「启用一键热改分流」并在 Clash Verge 刷新配置，即可毫秒级生效。"))
                                .font(.system(size: 10))
                                .foregroundStyle(alertOrange)
                        } else {
                            Text(L10n.t("Writes top rule, hot-reloads & verifies Mihomo, closes old sockets. Undo anytime.", "点击即写入置顶规则集、热重载核验并精准断开该目标旧连接；随时可点「撤销」还原。"))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8.5)
        .background(item.isLeak ? alertRed.opacity(0.12) : cardSurface)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(item.isLeak ? alertRed.opacity(0.55) : hairlineBorder, lineWidth: item.isLeak ? 1 : 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func appIconView(for item: LaneGroupItem, accent: Color) -> some View {
        let baseApp = item.appName.components(separatedBy: " · ").first ?? item.appName
        if let nsImg = AppIconCache.shared.icon(forProcessPath: item.sampleProcessPath, appName: baseApp) {
            Image(nsImage: nsImg)
                .resizable()
                .interpolation(.high)
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(accent.opacity(0.14))
                    .frame(width: 20, height: 20)
                Image(systemName: AppIconCache.shared.fallbackSymbol(for: baseApp, isDedicatedListener: item.isDedicatedListener))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
    }

    private func scopePill(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .font(.system(size: 10.5, weight: active ? .semibold : .regular))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(active ? Color.accentColor.opacity(0.16) : controlSurface)
            .foregroundStyle(active ? Color.accentColor : .primary)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? Color.accentColor.opacity(0.4) : hairlineBorder, lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .buttonStyle(.plain)
    }

    private func lanePickButton(
        _ label: String,
        symbol: String,
        color: Color,
        current: Bool,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10))
                    .foregroundStyle(disabled ? Color.secondary : color)
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(disabled ? .secondary : .primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5.5)
            .background(current ? color.opacity(0.16) : controlSurface)
            .overlay(RoundedRectangle(cornerRadius: 7.5).stroke(current ? color.opacity(0.5) : hairlineBorder, lineWidth: current ? 1 : 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1.0)
        .buttonStyle(.plain)
    }

    private func tagBackground(_ item: LaneGroupItem) -> Color {
        if item.isLeak { return alertRed.opacity(0.18) }
        if item.spikeBytesInWindow > 0 { return alertOrange.opacity(0.20) }
        if item.isShortLivedOnly { return alertOrange.opacity(0.16) }
        if item.tag == "HUD 规则" || item.tag == "HUD Rule" { return directColor.opacity(0.16) }
        if item.isFallback { return proxyColor.opacity(0.14) }
        return Color(nsColor: .quaternaryLabelColor).opacity(0.22)
    }

    private func tagForeground(_ item: LaneGroupItem) -> Color {
        if item.isLeak { return alertRed }
        if item.spikeBytesInWindow > 0 { return alertOrange }
        if item.isShortLivedOnly { return alertOrange }
        if item.tag == "HUD 规则" || item.tag == "HUD Rule" { return directColor }
        if item.isFallback { return proxyColor }
        return .secondary
    }

    // MARK: - Universal Region-Aware Node Quick-Switch & Delay Test Card

    private var proxyNodePickerCard: some View {
        let displayedNodes: [ProxyNodeItem] = {
            guard let region = selectedNodeRegion else { return store.proxyNodes }
            return store.proxyNodes.filter { $0.region == region || $0.isCurrent }
        }()

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        scopePill(L10n.t("All (\(store.proxyNodes.count))", "全部 (\(store.proxyNodes.count))"), active: selectedNodeRegion == nil) {
                            selectedNodeRegion = nil
                        }
                        ForEach(store.availableRegions) { reg in
                            scopePill("\(reg.flag) \(L10n.regionName(reg))", active: selectedNodeRegion == reg) {
                                selectedNodeRegion = (selectedNodeRegion == reg ? nil : reg)
                            }
                        }
                    }
                }

                Button {
                    store.switchToFastestNode(region: selectedNodeRegion)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(store.isAutoSelectingFastestNode ? L10n.t("Testing…", "选最快…") : L10n.t("Fastest", "切最快"))
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3.5)
                    .background(proxyColor)
                    .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                }
                .disabled(store.isAutoSelectingFastestNode || store.isSwitchingProxyNode || displayedNodes.isEmpty)
                .buttonStyle(.plain)
                .help(L10n.t("Benchmark filtered nodes and switch to lowest latency", "并发测速当前筛选范围内节点并自动切至最低延迟"))

                Button {
                    store.testRecommendedNodeDelays(region: selectedNodeRegion)
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(store.isBatchTestingDelays ? L10n.t("Testing…", "测速中…") : L10n.t("Ping", "测速"))
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(proxyColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(proxyColor.opacity(0.13))
                    .overlay(RoundedRectangle(cornerRadius: 6.5).stroke(proxyColor.opacity(0.38), lineWidth: 0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                }
                .disabled(store.isBatchTestingDelays || displayedNodes.isEmpty)
                .buttonStyle(.plain)

                Button {
                    isNodePickerExpanded = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(5)
                        .background(controlSurface)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("Close node picker", "关闭节点列表"))
            }

            if displayedNodes.isEmpty {
                Text(L10n.t("Loading proxy nodes from Clash Verge…", "正在从 Clash Verge 读取可用节点…"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3.5) {
                        ForEach(displayedNodes) { node in
                            proxyNodeRow(node)
                        }
                    }
                }
                .frame(maxHeight: 204)
            }
        }
        .padding(9.5)
        .background(cardSurface)
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(proxyColor.opacity(0.42), lineWidth: 0.8)
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func proxyNodeRow(_ node: ProxyNodeItem) -> some View {
        let isSwitchingThis = store.switchingNodeName == node.name

        return HStack(spacing: 7) {
            Button {
                store.selectProxyNode(node.name)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: node.isCurrent ? "checkmark.circle.fill" : (isSwitchingThis ? "arrow.triangle.2.circlepath" : "circle"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(node.isCurrent ? proxyColor : Color.secondary.opacity(0.6))

                    Text(node.name)
                        .font(.system(size: 11.5, weight: node.isCurrent ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if node.isCurrent {
                        Text(L10n.t("Active", "当前"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(proxyColor.opacity(0.16))
                            .foregroundStyle(proxyColor)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .disabled(store.isSwitchingProxyNode || store.isAutoSelectingFastestNode)
            .buttonStyle(.plain)

            Button {
                store.testSingleNodeDelay(node.name)
            } label: {
                Text(delayBadgeText(node))
                    .font(.system(size: 10, weight: .medium, design: .monospaced).monospacedDigit())
                    .foregroundStyle(delayBadgeForeground(node))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(controlSurface)
                    .overlay(RoundedRectangle(cornerRadius: 5.5).stroke(hairlineBorder, lineWidth: 0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
            }
            .disabled(node.isTesting)
            .buttonStyle(.plain)
            .help(L10n.t("Test latency for this node", "单独测速此节点"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(node.isCurrent ? proxyColor.opacity(0.12) : controlSurface.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
    }

    private func delayBadgeText(_ node: ProxyNodeItem) -> String {
        if node.isTesting { return L10n.t("Ping…", "测速…") }
        guard let ms = node.delayMs else { return L10n.t("Ping", "测速") }
        if ms <= 0 { return L10n.t("Timeout", "超时") }
        return "\(ms) ms"
    }

    private func delayBadgeForeground(_ node: ProxyNodeItem) -> Color {
        if node.isTesting { return .secondary }
        guard let ms = node.delayMs else { return .secondary }
        return delayColor(ms)
    }

    @ViewBuilder
    private func laneLatencyBadge(
        ms: Int?,
        isUnreachable: Bool,
        isProbing: Bool,
        color: (Int) -> Color,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        let labelText: String? = {
            if isProbing && ms == nil && !isUnreachable { return "…" }
            if isUnreachable { return L10n.t("timeout", "超时") }
            if let ms, ms > 0 { return "\(ms)ms" }
            return nil
        }()
        if let labelText {
            Button(action: action) {
                Text(labelText)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced).monospacedDigit())
                    .foregroundStyle(isUnreachable ? alertRed : (ms.map(color) ?? .secondary))
                    .opacity(isProbing ? 0.65 : 1)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(cardSurface)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(helpText)
        }
    }

    private func delayColor(_ ms: Int) -> Color {
        if ms <= 0 { return alertRed }
        if ms < 220 { return directColor }
        if ms < 480 { return alertOrange }
        return alertRed
    }

    private func directDelayColor(_ ms: Int) -> Color {
        if ms <= 0 { return alertRed }
        if ms < 80 { return directColor }
        if ms < 200 { return alertOrange }
        return alertRed
    }

    // MARK: - Unconnected Domain Route Simulator Card

    private func routeSimulationCard(_ sim: RouteSimulationResult) -> some View {
        let badgeAccent: Color = sim.isRejected ? alertRed : (sim.predictedLane.map(laneColor) ?? proxyColor)
        let badgeLabel: String = sim.isRejected ? L10n.t("Blocked (REJECT)", "已拦截 (REJECT)") : (sim.predictedLane.map { store.laneDisplayName($0) } ?? L10n.t("Proxy", "代理"))
        let badgeSymbol: String = sim.isRejected ? "xmark.shield.fill" : (sim.predictedLane.map(laneSymbol) ?? "globe")

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "compass.drawing")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(badgeAccent)
                Text(L10n.t("Route Simulator", "未连接域名试算"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                HStack(spacing: 3.5) {
                    Image(systemName: badgeSymbol)
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(badgeLabel)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .padding(.horizontal, 7.5)
                .padding(.vertical, 2.5)
                .background(badgeAccent.opacity(0.16))
                .foregroundStyle(badgeAccent)
                .clipShape(Capsule())
            }

            Text(sim.queriedHost)
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)

            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.t("Chain: \(sim.proxyChain.joined(separator: " → "))", "预计链路：\(sim.proxyChain.joined(separator: " → "))"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text(L10n.t("Rule: \(sim.matchedRuleText) · \(sim.ruleSourceLabel)", "命中规则：\(sim.matchedRuleText) · \(sim.ruleSourceLabel)"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                ForEach(sim.notes, id: \.self) { note in
                    Text("• \(note)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            if !sim.canPresetRule {
                Divider().opacity(0.25)
                HStack(spacing: 5) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Text(sim.cannotPresetReason ?? L10n.t("This address bypasses Clash routing rules.", "该地址绕开 Clash 规则引擎，无需预设分流。"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            } else if store.mountStatus == .ready {
                Divider().opacity(0.25)
                HStack(spacing: 5) {
                    Text(L10n.t("Preset:", "直接预设："))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    if store.settings.enableDedicatedLane {
                        lanePickButton(store.dedicatedLaneDisplayName, symbol: "shield.lefthalf.filled", color: dedicatedColor, current: sim.existingOverride?.lane == .dedicated, disabled: store.isApplyingRuleChange) {
                            store.applySimulatedDomainRule(host: sim.queriedHost, targetLane: .dedicated)
                        }
                    }
                    lanePickButton(store.proxyLaneShortName, symbol: "globe.asia.australia.fill", color: proxyColor, current: sim.existingOverride?.lane == .proxy, disabled: store.isApplyingRuleChange) {
                        store.applySimulatedDomainRule(host: sim.queriedHost, targetLane: .proxy)
                    }
                    lanePickButton(L10n.t("Direct", "直连"), symbol: "bolt.horizontal.fill", color: directColor, current: sim.existingOverride?.lane == .direct, disabled: store.isApplyingRuleChange) {
                        store.applySimulatedDomainRule(host: sim.queriedHost, targetLane: .direct)
                    }
                }
            }
        }
        .padding(10.5)
        .background(cardSurface)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(badgeAccent.opacity(0.45), lineWidth: 0.9)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Bypass Box

    private var bypassInfoBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.uturn.right.circle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(directColor)
                Text(L10n.t("Bypassing Clash (Always Direct)", "已走专用通道绕开 Clash（始终直连 · 不进连接表）"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            if !store.bypassSummary.tunExcludedCIDRs.isEmpty {
                Text(L10n.t(
                    "TUN exclude: \(store.bypassSummary.tunExcludedCIDRs.joined(separator: ", "))",
                    "TUN 路由排除：\(store.bypassSummary.tunExcludedCIDRs.joined(separator: "、"))"
                ))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            }
            if !store.bypassSummary.systemBypassDomains.isEmpty {
                Text(L10n.t(
                    "System bypass: \(store.bypassSummary.systemBypassDomains.prefix(5).joined(separator: ", ")) (\(store.bypassSummary.systemBypassDomains.count) total)",
                    "系统绕过白名单：\(store.bypassSummary.systemBypassDomains.prefix(6).joined(separator: ", ")) 等 \(store.bypassSummary.systemBypassDomains.count) 项"
                ))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardSurface)
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(directColor.opacity(0.38), style: StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    // MARK: - Tab 1: Unified Rules Overview

    private var rulesTabScrollView: some View {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filteredManaged = store.managedOverrides.filter { r in
            q.isEmpty
                || r.displayLabel.lowercased().contains(q)
                || r.value.lowercased().contains(q)
                || store.laneDisplayName(r.lane).lowercased().contains(q)
        }
        let filteredBase = store.clashBaseRules.filter { r in
            q.isEmpty
                || r.pattern.lowercased().contains(q)
                || r.source.lowercased().contains(q)
                || store.laneDisplayName(r.lane).lowercased().contains(q)
        }

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if filteredManaged.isEmpty && filteredBase.isEmpty, let sim = store.simulateRoute(for: searchText) {
                    routeSimulationCard(sim)
                }

                scriptManagementCard

                HStack(spacing: 6) {
                    Text(L10n.t("HUD Top-Priority Overrides", "本工具置顶规则（优先于所有订阅规则）"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("\(filteredManaged.count)")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(cardSurface)
                        .clipShape(Capsule())
                    Spacer()
                }
                .padding(.top, 2)

                if filteredManaged.isEmpty {
                    Text(q.isEmpty
                         ? L10n.t("No HUD override rules yet. Click Route on any connection in Live tab to add one.", "还没有通过 ClashVergeHUD 添加的规则。在「实时」点任意一项的「改分流」即可添加。")
                         : L10n.t("No matching override rules", "无匹配的置顶规则"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(cardSurface.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                } else {
                    ForEach(filteredManaged) { rule in
                        managedRuleRow(rule)
                    }
                }

                HStack(spacing: 6) {
                    Text(L10n.t("Existing Clash Verge Rules (Read-Only)", "Clash Verge 原有配置规则（只读展示）"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("\(filteredBase.count)")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(cardSurface)
                        .clipShape(Capsule())
                    Spacer()
                }
                .padding(.top, 6)

                ForEach(filteredBase) { r in
                    HStack(spacing: 8) {
                        Image(systemName: laneSymbol(r.lane))
                            .font(.system(size: 11))
                            .foregroundStyle(laneColor(r.lane))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.pattern)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(r.source)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(store.laneDisplayName(r.lane))
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(laneColor(r.lane).opacity(0.14))
                            .foregroundStyle(laneColor(r.lane))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7.5)
                    .background(cardSurface)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
        }
    }

    private var scriptManagementCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Circle()
                    .fill(store.mountStatus == .ready ? directColor : (store.mountStatus == .mountedPendingReload ? alertOrange : .secondary))
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text(mountStatusTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(store.loopbackListening
                         ? L10n.t("Local rule loopback 127.0.0.1:17899 active", "本机规则回环 127.0.0.1:17899 运行正常")
                         : (store.loopbackError ?? L10n.t("Starting local rule server…", "正在启动本机规则服务…")))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()

                if store.mountStatus == .notMounted {
                    if !confirmingRulesMount {
                        Button(L10n.t("Enable", "启用改分流")) {
                            confirmingRulesMount = true
                        }
                        .disabled(store.isApplyingRuleChange)
                        .font(.system(size: 10.5, weight: .semibold))
                        .buttonStyle(AppleSurfacePillButton(surface: controlSurface, border: hairlineBorder))
                    }
                } else if !confirmingRestore {
                    HStack(spacing: 5) {
                        if store.isMountedScriptOutdated {
                            Button(L10n.t("Update Script", "更新脚本")) {
                                store.enableOneClickReroute()
                            }
                            .disabled(store.isApplyingRuleChange)
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(alertOrange)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .buttonStyle(.plain)
                        }
                        Button(L10n.t("Restore", "还原原脚本")) {
                            confirmingRestore = true
                        }
                        .disabled(store.isApplyingRuleChange)
                        .font(.system(size: 10.5, weight: .medium))
                        .buttonStyle(FooterGhostButton(tint: .secondary, surface: controlSurface, border: hairlineBorder))
                    }
                }
            }

            if store.isMountedScriptOutdated && store.mountStatus != .notMounted {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(alertOrange)
                    Text(L10n.t(
                        "Settings changed since script mount. Click Update Script and reload your profile once in Clash Verge.",
                        "专属出口或策略组设置已更新，请点「更新脚本」并在 Clash Verge 重载一次配置使新设置生效。"
                    ))
                    .font(.system(size: 10))
                    .foregroundStyle(alertOrange)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
            }

            if confirmingRulesMount && store.mountStatus == .notMounted {
                HStack(spacing: 6) {
                    Text(L10n.t("Backs up script and validates JS before mounting:", "将先备份原增强脚本并做语法校验后写入："))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.t("Cancel", "取消")) {
                        confirmingRulesMount = false
                    }
                    .font(.system(size: 10.5))
                    .buttonStyle(FooterGhostButton(tint: .secondary, surface: controlSurface, border: hairlineBorder))

                    Button(L10n.t("Confirm", "确认挂载")) {
                        confirmingRulesMount = false
                        store.enableOneClickReroute()
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(proxyColor)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .buttonStyle(.plain)
                }
            }

            if confirmingRestore {
                HStack(spacing: 6) {
                    Text(L10n.t("Restore original Clash enhance script?", "确认还原 Clash 原始增强脚本？"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.t("Cancel", "取消")) {
                        confirmingRestore = false
                    }
                    .font(.system(size: 10.5))
                    .buttonStyle(FooterGhostButton(tint: .secondary, surface: controlSurface, border: hairlineBorder))

                    Button(L10n.t("Restore", "确认还原")) {
                        confirmingRestore = false
                        store.restoreOriginalClashScript()
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(alertRed)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .background(cardSurface)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var dedicatedProxySelectionSummary: String {
        let selected = store.settings.dedicatedProxyNames.filter { !$0.isEmpty }
        if selected.isEmpty {
            if let autoPrimary = store.primaryDedicatedProxyName {
                let count = store.effectiveDedicatedProxyNames.count
                return count > 1 ? "\(autoPrimary) +\(count - 1)" : autoPrimary
            }
            return L10n.t("Auto", "自动")
        }
        return selected.count > 1 ? "\(selected[0]) +\(selected.count - 1)" : selected[0]
    }

    private var mountStatusTitle: String {
        switch store.mountStatus {
        case .ready: return L10n.t("Hot-Reroute Ready", "一键热改分流已就绪")
        case .mountedPendingReload: return L10n.t("Mounted — Reload Profile in Clash Verge", "脚本已挂载，等待 Clash Verge 刷新")
        case .notMounted: return L10n.t("Hot-Reroute Not Enabled", "一键改分流尚未启用")
        }
    }

    private func managedRuleRow(_ rule: RuleOverride) -> some View {
        HStack(spacing: 8) {
            Image(systemName: laneSymbol(rule.lane))
                .font(.system(size: 11))
                .foregroundStyle(laneColor(rule.lane))

            VStack(alignment: .leading, spacing: 2) {
                Text(rule.displayLabel)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(rule.matchType.badgeText) · \(rule.mihomoRuleLine)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            Text(store.laneDisplayName(rule.lane))
                .font(.system(size: 10.5, weight: .medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(laneColor(rule.lane).opacity(0.14))
                .foregroundStyle(laneColor(rule.lane))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            Button {
                store.deleteManagedOverride(rule)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(alertRed.opacity(0.85))
                    .padding(5)
                    .background(controlSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .disabled(store.isApplyingRuleChange)
            .buttonStyle(.plain)
            .help(L10n.t("Delete rule and hot-reload Clash core", "删除此规则并立刻热重载 Clash 内核"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .background(cardSurface)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(laneColor(rule.lane).opacity(0.32), lineWidth: 0.7))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Tab 2: Settings

    private var settingsTabScrollView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                // 1) General, Language & Appearance
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L10n.t("Language / 语言", "界面语言 / Language"))
                            .font(.system(size: 11.5, weight: .semibold))
                        Spacer()
                        Picker("", selection: Binding(
                            get: { store.settings.appLanguage },
                            set: { lang in store.updateSettings { $0.appLanguage = lang } }
                        )) {
                            Text(L10n.t("System", "跟随系统")).tag(AppLanguage.system)
                            Text("English").tag(AppLanguage.en)
                            Text("简体中文").tag(AppLanguage.zhHans)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 210)
                    }

                    Divider().opacity(0.25)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.t("Launch at Login", "开机自动启动"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.primary)
                            Text(store.launchAtLoginStatus.statusText)
                                .font(.system(size: 10))
                                .foregroundStyle(store.launchAtLoginStatus == .requiresApproval ? alertOrange : .secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { store.launchAtLoginStatus.isRegistered },
                            set: { store.setLaunchAtLogin($0) }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }

                    if store.launchAtLoginStatus == .requiresApproval {
                        Button(L10n.t("Open System Settings › Login Items", "打开系统设置「登录项」批准")) {
                            store.openSystemLoginItemsSettings()
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .buttonStyle(AppleSurfacePillButton(surface: controlSurface, border: hairlineBorder))
                    }

                    Divider().opacity(0.25)

                    HStack {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(L10n.t("Auto-Hide Pill in Full Screen", "全屏应用时自动隐藏胶囊"))
                                .font(.system(size: 11.5, weight: .medium))
                            Text(L10n.t("Hides while watching video or presenting (reappears on critical alerts)", "看全屏视频或演示时自动隐身（遇红警仍会现身）"))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { store.settings.hidePillInFullScreen },
                            set: { val in store.updateSettings { $0.hidePillInFullScreen = val } }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }

                    Divider().opacity(0.25)

                    HStack {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(L10n.t("Quiet Edge-Peeking Mode", "平时半藏贴边模式"))
                                .font(.system(size: 11.5, weight: .medium))
                            Text(L10n.t("Tucks pill halfway into screen edge when idle; pops out on hover", "无告警时半缩入屏幕边缘降低存在感，鼠标划过照常弹出"))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { store.settings.quietEdgePeekingMode },
                            set: { val in store.updateSettings { $0.quietEdgePeekingMode = val } }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }

                    if !store.availableSelectorGroups.isEmpty {
                        Divider().opacity(0.25)
                        HStack {
                            Text(L10n.t("Main Proxy Group", "主代理策略组"))
                                .font(.system(size: 11.5, weight: .medium))
                            Spacer()
                            Menu {
                                Button(L10n.t("Auto-detect", "自动识别")) {
                                    store.updateSettings { $0.mainSelectorGroupOverride = "" }
                                }
                                Divider()
                                ForEach(store.availableSelectorGroups, id: \.self) { g in
                                    Button(g) {
                                        store.updateSettings { $0.mainSelectorGroupOverride = g }
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(store.settings.mainSelectorGroupOverride.isEmpty
                                         ? L10n.t("Auto (\(store.mainSelectorGroupName))", "自动 (\(store.mainSelectorGroupName))")
                                         : store.settings.mainSelectorGroupOverride)
                                        .font(.system(size: 11))
                                        .lineLimit(1)
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 8.5))
                                }
                                .foregroundStyle(Color.accentColor)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                    }
                }
                .padding(10.5)
                .background(cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                // 2) Quota & Traffic Spike Guards
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L10n.t("Quota & Traffic Spike Guards", "流量与偷跑守卫"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        if hasCustomizedAlertThresholds {
                            Button(L10n.t("Reset", "恢复默认")) {
                                store.resetAlertThresholdsToDefault()
                            }
                            .font(.system(size: 10))
                            .buttonStyle(FooterGhostButton(tint: .secondary, surface: controlSurface, border: hairlineBorder))
                        }
                    }

                    Divider().opacity(0.25)

                    HStack {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(L10n.t("Low Quota & Expiry Alerts", "流量低余量与快到期提醒"))
                                .font(.system(size: 11.5, weight: .medium))
                            Text(L10n.t("Amber badge & notification when quota or days drop below threshold", "百分比、GB 余量或到期天数触线时橙色预警"))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { store.settings.enableQuotaAlert },
                            set: { val in store.updateSettings { $0.enableQuotaAlert = val } }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }

                    if store.settings.enableQuotaAlert {
                        thresholdStepperRow(
                            label: L10n.t("Low quota %", "低余量比例线"),
                            valueText: "< \(store.settings.lowQuotaPercentThreshold)%",
                            onMinus: { store.updateSettings { $0.lowQuotaPercentThreshold = max(5, $0.lowQuotaPercentThreshold - 5) } },
                            onPlus: { store.updateSettings { $0.lowQuotaPercentThreshold = min(50, $0.lowQuotaPercentThreshold + 5) } }
                        )
                        thresholdStepperRow(
                            label: L10n.t("Low quota GB", "低余量绝对值"),
                            valueText: "< \(Int(store.settings.lowQuotaGBThreshold)) GB",
                            onMinus: { store.updateSettings { $0.lowQuotaGBThreshold = max(5, $0.lowQuotaGBThreshold - 5) } },
                            onPlus: { store.updateSettings { $0.lowQuotaGBThreshold = min(200, $0.lowQuotaGBThreshold + 5) } }
                        )
                        thresholdStepperRow(
                            label: L10n.t("Expiry notice", "套餐到期提醒"),
                            valueText: L10n.t("< \(store.settings.expiryWarningDays)d", "< \(store.settings.expiryWarningDays) 天"),
                            onMinus: { store.updateSettings { $0.expiryWarningDays = max(1, $0.expiryWarningDays - 1) } },
                            onPlus: { store.updateSettings { $0.expiryWarningDays = min(30, $0.expiryWarningDays + 1) } }
                        )
                    }

                    Divider().opacity(0.25)

                    HStack {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(L10n.t("5-Minute Proxy Traffic Spike Alert", "5 分钟代理流量暴增防偷跑"))
                                .font(.system(size: 11.5, weight: .medium))
                            Text(L10n.t("Flags any app burning proxy bandwidth faster than expected", "单软件 5 分钟内走代理增量超标时提醒并高亮"))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { store.settings.enableSpikeAlert },
                            set: { val in store.updateSettings { $0.enableSpikeAlert = val } }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }

                    if store.settings.enableSpikeAlert {
                        thresholdStepperRow(
                            label: L10n.t("5-min threshold", "5 分钟暴增阈值"),
                            valueText: "> \(store.settings.spikeThresholdMB) MB",
                            onMinus: { store.updateSettings { $0.spikeThresholdMB = max(100, $0.spikeThresholdMB - 100) } },
                            onPlus: { store.updateSettings { $0.spikeThresholdMB = min(3000, $0.spikeThresholdMB + 100) } }
                        )
                    }
                }
                .padding(10.5)
                .background(cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                // 3) Optional Dedicated / Static Exit Lane
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(L10n.t("Dedicated / Static IP Lane (Optional)", "专属 / 静态 IP 出口（可选）"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(L10n.t("Adds a 3rd lane with AI leak guard, silent health checks & cycle alerts", "开启后新增第三泳道，支持高危 AI 走偏守卫、断连体检与续费提醒"))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { store.settings.enableDedicatedLane },
                            set: { val in store.updateSettings { $0.enableDedicatedLane = val } }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }

                    if store.settings.enableDedicatedLane {
                        Divider().opacity(0.25)

                        HStack(spacing: 6) {
                            Text(L10n.t("Dedicated Proxy", "专属代理节点"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Menu {
                                Button {
                                    store.updateSettings { $0.dedicatedProxyNames = [] }
                                } label: {
                                    if store.settings.dedicatedProxyNames.isEmpty {
                                        Label(L10n.t("Auto (custom proxies)", "自动读取自定义代理"), systemImage: "checkmark")
                                    } else {
                                        Text(L10n.t("Auto (custom proxies)", "自动读取自定义代理"))
                                    }
                                }
                                Divider()
                                ForEach(store.availableDedicatedProxyCandidates, id: \.self) { p in
                                    let isSelected = store.settings.dedicatedProxyNames.contains(p)
                                    Button {
                                        store.updateSettings { s in
                                            if let idx = s.dedicatedProxyNames.firstIndex(of: p) {
                                                s.dedicatedProxyNames.remove(at: idx)
                                            } else {
                                                s.dedicatedProxyNames.append(p)
                                            }
                                        }
                                    } label: {
                                        if isSelected {
                                            Label(p, systemImage: "checkmark")
                                        } else {
                                            Text(p)
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(dedicatedProxySelectionSummary)
                                        .font(.system(size: 11, design: .monospaced))
                                        .lineLimit(1)
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 8.5))
                                }
                                .foregroundStyle(dedicatedColor)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }

                        if store.isMountedScriptOutdated && store.mountStatus != .notMounted {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(alertOrange)
                                Text(L10n.t("Update mounted script to apply changes", "需更新挂载脚本使专属出口生效"))
                                    .font(.system(size: 10))
                                    .foregroundStyle(alertOrange)
                                Spacer()
                                Button(L10n.t("Update", "更新脚本")) {
                                    store.enableOneClickReroute()
                                }
                                .disabled(store.isApplyingRuleChange)
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(alertOrange)
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .buttonStyle(.plain)
                            }
                        }

                        HStack(spacing: 6) {
                            Text(L10n.t("Lane Label", "泳道显示名称"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer()
                            TextField(L10n.t("e.g. Static JP", "如：静态日本 IP"), text: $dedicatedLabelDraft)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11))
                                .frame(width: 116)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3.5)
                                .background(fieldSurface)
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .onAppear { dedicatedLabelDraft = store.settings.dedicatedLaneLabel }
                                .onSubmit {
                                    store.updateSettings { $0.dedicatedLaneLabel = dedicatedLabelDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
                                    NSApp.keyWindow?.makeFirstResponder(nil)
                                }
                            Button(L10n.t("Save", "保存")) {
                                store.updateSettings { $0.dedicatedLaneLabel = dedicatedLabelDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
                                NSApp.keyWindow?.makeFirstResponder(nil)
                            }
                            .font(.system(size: 10, weight: .semibold))
                            .buttonStyle(FooterGhostButton(tint: Color.accentColor, surface: controlSurface, border: hairlineBorder))
                        }

                        Divider().opacity(0.25)

                        HStack {
                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(L10n.t("AI Route Leak Guard", "高危 AI 走偏红盾守卫"))
                                    .font(.system(size: 11.5, weight: .medium))
                                Text(L10n.t("Detects guarded AI apps/domains routing over shared proxy or direct", "高危 AI 目标误走共享节点或直连时主动拦截提醒"))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { store.settings.enableHighRiskGuard },
                                set: { val in store.updateSettings { $0.enableHighRiskGuard = val } }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                        }

                        if store.settings.enableHighRiskGuard {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(L10n.t("Silent Auto-Pullback to Dedicated", "走偏时先自动拉回专属出口"))
                                        .font(.system(size: 11, weight: .medium))
                                    Text(L10n.t("Self-heals via top rule + drops old socket; alerts only if pullback fails", "静默写规则拉回并断旧连，拉不回时再弹窗预警"))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { store.settings.autoPullbackHighRiskLeaks },
                                    set: { val in store.updateSettings { $0.autoPullbackHighRiskLeaks = val } }
                                ))
                                .toggleStyle(.switch)
                                .labelsHidden()
                            }

                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(L10n.t("Fail-Closed Strict Disconnect", "拉不回时强硬断连止血"))
                                        .font(.system(size: 11, weight: .medium))
                                    Text(L10n.t("Continuously drops unresolved leaking sockets instead of allowing shared proxy", "未挂载、冷却中或拉回失败时持续掐断走偏连接，宁断连不泄漏"))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { store.settings.strictKillUnresolvedLeaks },
                                    set: { val in store.updateSettings { $0.strictKillUnresolvedLeaks = val } }
                                ))
                                .toggleStyle(.switch)
                                .labelsHidden()
                            }
                        }

                        Divider().opacity(0.25)

                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(L10n.t("Silent Reachability Health Check", "断连静默体检"))
                                    .font(.system(size: 11, weight: .medium))
                                Text(staticIPHealthSummaryText)
                                    .font(.system(size: 10))
                                    .foregroundStyle(store.isStaticIPUnhealthy ? alertRed : .secondary)
                            }
                            Spacer()
                            Button(store.isProbingStaticIPHealth ? "…" : L10n.t("Check", "立即检测")) {
                                store.recheckStaticIPHealthNow()
                            }
                            .disabled(store.isProbingStaticIPHealth || !store.isConnected || store.primaryDedicatedProxyName == nil)
                            .font(.system(size: 10))
                            .buttonStyle(FooterGhostButton(tint: .secondary, surface: controlSurface, border: hairlineBorder))

                            Toggle("", isOn: Binding(
                                get: { store.settings.enableStaticIPHealthCheck },
                                set: { val in store.updateSettings { $0.enableStaticIPHealthCheck = val } }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                        }

                        Divider().opacity(0.25)

                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(L10n.t("Exit IP Drift Detection", "真实出口 IP 漂移检测"))
                                    .font(.system(size: 11, weight: .medium))
                                Text(exitIPDriftSummaryText)
                                    .font(.system(size: 10))
                                    .foregroundStyle(store.isExitIPDrifted ? alertRed : .secondary)
                            }
                            Spacer()
                            Button(store.isProbingExitIP ? "…" : L10n.t("Verify", "立即核验")) {
                                store.recheckExitIPNow()
                            }
                            .disabled(store.isProbingExitIP || store.settings.expectedDedicatedExitIP.isEmpty)
                            .font(.system(size: 10))
                            .buttonStyle(FooterGhostButton(tint: .secondary, surface: controlSurface, border: hairlineBorder))

                            Toggle("", isOn: Binding(
                                get: { store.settings.enableExitIPDriftCheck },
                                set: { val in store.updateSettings { $0.enableExitIPDriftCheck = val } }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                        }

                        if store.settings.enableExitIPDriftCheck {
                            HStack(spacing: 6) {
                                Text(L10n.t("Expected IP", "期望出口 IP"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                TextField("203.0.113.10", text: $expectedExitIPDraft)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(width: 124)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3.5)
                                    .background(fieldSurface)
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .onAppear { expectedExitIPDraft = store.settings.expectedDedicatedExitIP }
                                    .onChange(of: store.settings.expectedDedicatedExitIP) { _, next in expectedExitIPDraft = next }
                                    .onSubmit {
                                        if store.updateExpectedDedicatedExitIP(expectedExitIPDraft) {
                                            NSApp.keyWindow?.makeFirstResponder(nil)
                                        }
                                    }
                                Button(L10n.t("Save", "保存")) {
                                    if store.updateExpectedDedicatedExitIP(expectedExitIPDraft) {
                                        NSApp.keyWindow?.makeFirstResponder(nil)
                                    }
                                }
                                .font(.system(size: 10, weight: .semibold))
                                .buttonStyle(FooterGhostButton(tint: Color.accentColor, surface: controlSurface, border: hairlineBorder))
                            }

                            HStack(spacing: 6) {
                                Text(L10n.t("Probe Proxy", "检测代理"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                TextField(
                                    store.autoDetectedExitProbeProxy ?? "http://127.0.0.1:17897",
                                    text: $exitProbeProxyDraft
                                )
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .frame(width: 152)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3.5)
                                    .background(fieldSurface)
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .onAppear { exitProbeProxyDraft = store.settings.dedicatedExitProbeProxy }
                                    .onChange(of: store.settings.dedicatedExitProbeProxy) { _, next in exitProbeProxyDraft = next }
                                    .onSubmit {
                                        if store.updateDedicatedExitProbeProxy(exitProbeProxyDraft) {
                                            NSApp.keyWindow?.makeFirstResponder(nil)
                                        }
                                    }
                                Button(L10n.t("Save", "保存")) {
                                    if store.updateDedicatedExitProbeProxy(exitProbeProxyDraft) {
                                        NSApp.keyWindow?.makeFirstResponder(nil)
                                    }
                                }
                                .font(.system(size: 10, weight: .semibold))
                                .buttonStyle(FooterGhostButton(tint: Color.accentColor, surface: controlSurface, border: hairlineBorder))
                            }
                        }

                        Divider().opacity(0.25)

                        HStack {
                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(L10n.t("Renewal Cycle Reminder", "专属 IP 续费周期提醒"))
                                    .font(.system(size: 11.5, weight: .medium))
                                if let st = store.quotaGuardStatus.staticIPStatus {
                                    Text(L10n.t(
                                        "Due \(st.cycleEndISO) (\(st.daysRemaining <= 0 ? "expired" : "\(st.daysRemaining)d left"))",
                                        "当前到期 \(st.cycleEndISO)（\(st.daysRemaining <= 0 ? "已到期" : "还剩 \(st.daysRemaining) 天")）"
                                    ))
                                    .font(.system(size: 10))
                                    .foregroundStyle(st.isExpired ? alertRed : (st.isWarningSoon ? alertOrange : .secondary))
                                } else {
                                    Text(L10n.t("Set purchase start date to track recurring renewal dates", "填写起始购买日即可按周期提前预警"))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { store.settings.enableStaticIPExpiryAlert },
                                set: { val in store.updateSettings { $0.enableStaticIPExpiryAlert = val } }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                        }

                        if store.settings.enableStaticIPExpiryAlert {
                            HStack(spacing: 6) {
                                Text(L10n.t("Cycle start", "起始购买日"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                TextField("YYYY-MM-DD", text: $staticIPStartDraft)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(width: 92)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3.5)
                                    .background(fieldSurface)
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .onAppear { staticIPStartDraft = store.settings.staticIPCycleStartISO }
                                    .onChange(of: store.settings.staticIPCycleStartISO) { _, next in staticIPStartDraft = next }
                                    .onSubmit {
                                        if store.updateStaticIPCycleStartISO(staticIPStartDraft) {
                                            NSApp.keyWindow?.makeFirstResponder(nil)
                                        }
                                    }
                                Button(L10n.t("Save", "保存")) {
                                    if store.updateStaticIPCycleStartISO(staticIPStartDraft) {
                                        NSApp.keyWindow?.makeFirstResponder(nil)
                                    }
                                }
                                .font(.system(size: 10, weight: .semibold))
                                .buttonStyle(FooterGhostButton(tint: Color.accentColor, surface: controlSurface, border: hairlineBorder))
                            }

                            thresholdStepperRow(
                                label: L10n.t("Cycle length", "循环周期"),
                                valueText: L10n.t("\(store.settings.staticIPCycleDays)d", "\(store.settings.staticIPCycleDays) 天"),
                                onMinus: { store.updateSettings { $0.staticIPCycleDays = max(7, $0.staticIPCycleDays - 1) } },
                                onPlus: { store.updateSettings { $0.staticIPCycleDays = min(365, $0.staticIPCycleDays + 1) } }
                            )

                            thresholdStepperRow(
                                label: L10n.t("Warn before", "到期前提醒"),
                                valueText: L10n.t("\(store.settings.staticIPWarningDays)d prior", "提前 \(store.settings.staticIPWarningDays) 天"),
                                onMinus: { store.updateSettings { $0.staticIPWarningDays = max(1, $0.staticIPWarningDays - 1) } },
                                onPlus: { store.updateSettings { $0.staticIPWarningDays = min(15, $0.staticIPWarningDays + 1) } }
                            )

                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(L10n.t("Auto-rollover if still reachable", "超期仍可用时自动滚入下周期"))
                                        .font(.system(size: 11, weight: .medium))
                                    Text(L10n.t("Advances cycle automatically when active probe succeeds past due date", "满周期检测仍连通，自动顺延下一个周期"))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { store.settings.staticIPAutoRolloverIfAlive },
                                    set: { val in store.updateSettings { $0.staticIPAutoRolloverIfAlive = val } }
                                ))
                                .toggleStyle(.switch)
                                .labelsHidden()
                            }

                            HStack {
                                Spacer()
                                Button(L10n.t("Renewed +\(store.settings.staticIPCycleDays)d", "手动已续费 +\(store.settings.staticIPCycleDays) 天")) {
                                    store.renewStaticIPCycleNow()
                                }
                                .font(.system(size: 10.5, weight: .medium))
                                .buttonStyle(FooterGhostButton(tint: dedicatedColor, surface: controlSurface, border: hairlineBorder))
                            }
                        }
                    }
                }
                .padding(10.5)
                .background(cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                // 4) High-Risk Guard Keywords
                if store.settings.enableDedicatedLane {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(L10n.t("AI Guard Watchlist (\(store.settings.highRiskKeywords.count))", "高危 AI 守卫名单 (\(store.settings.highRiskKeywords.count))"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            if store.settings.highRiskKeywords != HUDSettings.defaultHighRiskKeywords {
                                Button(L10n.t("Reset", "恢复默认名单")) {
                                    store.resetHighRiskKeywordsToDefault()
                                }
                                .font(.system(size: 10))
                                .buttonStyle(FooterGhostButton(tint: .secondary, surface: controlSurface, border: hairlineBorder))
                            }
                        }

                        HStack(spacing: 6) {
                            TextField(L10n.t("Add domain or app (e.g. claude.ai, cursor.app)", "新增域名或软件（如 claude.ai、cursor.app）"), text: $newGuardKeyword)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(fieldSurface)
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .onSubmit { submitNewGuardKeyword() }

                            Button(L10n.t("Add", "添加")) { submitNewGuardKeyword() }
                                .disabled(newGuardKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .font(.system(size: 10.5, weight: .semibold))
                                .buttonStyle(AppleSurfacePillButton(surface: controlSurface, border: hairlineBorder))
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 5)], alignment: .leading, spacing: 5) {
                            ForEach(store.settings.highRiskKeywords, id: \.self) { kw in
                                HStack(spacing: 4) {
                                    Text(kw)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 2)
                                    Button {
                                        store.removeHighRiskKeyword(kw)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help(L10n.t("Remove \(kw)", "移除 \(kw)"))
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3.5)
                                .background(controlSurface)
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                        }
                    }
                    .padding(10.5)
                    .background(cardSurface)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // 5) Enhance Script Mount & Custom Socket
                scriptManagementCard

                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.t("Mihomo Unix Socket (leave blank to auto-detect)", "Mihomo Socket 路径（留空自动探测）"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField(L10n.t("Auto-detects Service & Sidecar sockets", "自动探测 Service / Sidecar Socket"), text: $customSocketDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 10.5, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(fieldSurface)
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .onAppear { customSocketDraft = store.settings.customSocketPath }
                            .onSubmit {
                                store.updateSettings { $0.customSocketPath = customSocketDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
                                NSApp.keyWindow?.makeFirstResponder(nil)
                            }
                        Button(L10n.t("Save", "保存")) {
                            store.updateSettings { $0.customSocketPath = customSocketDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
                            NSApp.keyWindow?.makeFirstResponder(nil)
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .buttonStyle(FooterGhostButton(tint: Color.accentColor, surface: controlSurface, border: hairlineBorder))
                    }
                }
                .padding(10)
                .background(cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
        }
    }

    private func submitNewGuardKeyword() {
        let trimmed = newGuardKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = store.addHighRiskKeyword(trimmed)
        newGuardKeyword = ""
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    private func thresholdStepperRow(
        label: String,
        valueText: String,
        onMinus: @escaping () -> Void,
        onPlus: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Button(action: onMinus) {
                Image(systemName: "minus")
                    .font(.system(size: 9.5, weight: .bold))
                    .frame(width: 20, height: 18)
                    .background(controlSurface)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(hairlineBorder, lineWidth: 0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(.plain)

            Text(valueText)
                .font(.system(size: 11, weight: .semibold, design: .monospaced).monospacedDigit())
                .frame(minWidth: 68, alignment: .center)

            Button(action: onPlus) {
                Image(systemName: "plus")
                    .font(.system(size: 9.5, weight: .bold))
                    .frame(width: 20, height: 18)
                    .background(controlSurface)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(hairlineBorder, lineWidth: 0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func laneColor(_ lane: RouteLane) -> Color {
        switch lane {
        case .dedicated: return dedicatedColor
        case .proxy: return proxyColor
        case .direct: return directColor
        }
    }

    private func laneSymbol(_ lane: RouteLane) -> String {
        switch lane {
        case .dedicated: return "shield.lefthalf.filled"
        case .proxy: return "globe.asia.australia.fill"
        case .direct: return "bolt.horizontal.fill"
        }
    }

    private var staticIPHealthSummaryText: String {
        if !store.settings.enableStaticIPHealthCheck {
            return L10n.t("Background probe disabled", "已关闭后台连通体检")
        }
        if store.isStaticIPUnhealthy {
            return L10n.t("Unreachable (2 consecutive timeouts)", "当前不可达（连续 2 次超时）")
        }
        if let ms = store.staticIPLatencyMs, ms > 0 {
            return L10n.t("Every 3m · Last latency \(ms) ms", "每 3 分钟静默体检 · 最近连通 \(ms) ms")
        }
        return L10n.t("Checks every 3m; alerts after 2 consecutive timeouts", "每 3 分钟低频轻测，连续 2 次超时才提醒")
    }

    private var exitIPDriftSummaryText: String {
        if !store.settings.enableExitIPDriftCheck {
            return L10n.t("Verifies real public exit IP through dedicated proxy", "定时通过专属代理核对真实出口 IP 是否漂移")
        }
        if store.isExitIPDrifted {
            return L10n.t(
                "DRIFTED: got \(store.detectedDedicatedExitIP ?? "?") (expected \(store.settings.expectedDedicatedExitIP))",
                "出口漂移：实测 \(store.detectedDedicatedExitIP ?? "?")（期望 \(store.settings.expectedDedicatedExitIP)）"
            )
        }
        if let err = store.exitIPProbeError {
            return err
        }
        if let detected = store.detectedDedicatedExitIP {
            return L10n.t("Every 10m · Verified \(detected)", "每 10 分钟核对 · 当前出口 \(detected) 一致")
        }
        return L10n.t("Checks every 10m via dedicated proxy", "每 10 分钟通过专属代理核对一次真实出口 IP")
    }

    private func disconnectedState(_ err: String) -> some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "bolt.slash.circle")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            Text(err)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button {
                store.launchClashVergeApp()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "power.circle.fill")
                        .font(.system(size: 12))
                    Text(L10n.t("Launch Clash Verge", "一键启动 Clash Verge"))
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(proxyColor)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            Spacer()
        }
    }

    private func feedbackToastBar(_ toast: ActionFeedbackToast) -> some View {
        HStack(spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(toast.isError ? alertRed : directColor)

            Text(toast.message)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .lineLimit(2)

            Spacer(minLength: 4)

            if toast.showUndo && store.canUndo {
                Button(L10n.t("Undo", "撤销上一步")) {
                    store.undoLastRuleAction()
                }
                .disabled(store.isApplyingRuleChange)
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }

            Button(L10n.t("Dismiss", "关闭")) {
                store.feedbackToast = nil
            }
            .font(.system(size: 10.5))
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background((toast.isError ? alertRed : directColor).opacity(0.08))
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Circle().fill(store.isConnected ? directColor : .secondary).frame(width: 6, height: 6)
                Text(store.isConnected ? L10n.t("Live · Clash Verge", "实时直连 Clash Verge") : L10n.t("Offline", "未连接"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            if store.rejectedCount > 0 {
                Text(L10n.t("· Blocked \(store.rejectedCount)", "· 拦UDP/广告 \(store.rejectedCount)"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if store.canUndo {
                Button(L10n.t("Undo", "撤销上一步")) {
                    store.undoLastRuleAction()
                }
                .disabled(store.isApplyingRuleChange)
                .font(.system(size: 10.5, weight: .medium))
                .buttonStyle(FooterGhostButton(tint: Color.accentColor, surface: controlSurface, border: hairlineBorder))
                .help(store.latestUndoDescription ?? L10n.t("Undo last route override", "撤销最近一次分流改动"))
            }

            Button(L10n.t("Quit", "退出")) {
                onQuit()
            }
            .font(.system(size: 10.5, weight: .medium))
            .buttonStyle(FooterGhostButton(tint: .secondary, surface: controlSurface, border: hairlineBorder))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8.5)
    }
}

private struct AppleSurfacePillButton: ButtonStyle {
    let surface: Color
    let border: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 8.5)
            .padding(.vertical, 4.5)
            .background(surface.opacity(configuration.isPressed ? 0.95 : 1.0))
            .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(border, lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
    }
}

private struct FooterGhostButton: ButtonStyle {
    let tint: Color
    let surface: Color
    let border: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(surface.opacity(configuration.isPressed ? 1.0 : 0.72))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(border, lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
