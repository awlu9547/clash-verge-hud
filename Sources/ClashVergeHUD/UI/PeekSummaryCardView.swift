import SwiftUI
import AppKit

/// Lightweight hover peek card (296 × 158) shown after 0.10s hover over the micro-pill.
struct PeekSummaryCardView: View {
    @ObservedObject var store: TrafficMonitorStore
    let onExpandAll: () -> Void
    let onExpandLane: (RouteLane) -> Void
    let onQuit: () -> Void

    private let dedicatedColor = Color.indigo
    private let proxyColor = Color.blue
    private let directColor = Color.green
    private let alertRed = Color.red
    private let alertOrange = Color.orange

    private var tileSurface: Color { Color(nsColor: .controlBackgroundColor).opacity(0.62) }
    private var hairlineBorder: Color { Color(nsColor: .separatorColor).opacity(0.45) }

    private var isQuotaWarning: Bool {
        store.hasAmberWarning
    }

    private var quotaBarColor: Color {
        if store.quotaGuardStatus.isLowQuota { return alertRed }
        if store.quotaGuardStatus.isExpiringSoon || (store.quota.remainingRatio < 0.25 && store.quota.totalBytes > 0) { return alertOrange }
        return proxyColor
    }

    private var statusDotColor: Color {
        if store.currentHandleAlertMode.isCritical { return alertRed }
        if !store.isConnected { return .secondary }
        if isQuotaWarning { return alertOrange }
        return directColor
    }

    var body: some View {
        let _ = store.settings.appLanguage
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer()
                Capsule()
                    .fill(Color(nsColor: .tertiaryLabelColor).opacity(0.38))
                    .frame(width: 28, height: 3.5)
                Spacer()
            }
            .help(L10n.t("Drag anywhere to reposition the pill dock", "按住卡片任意位置可自由拖动，收起后胶囊将停在新位置"))

            VStack(alignment: .leading, spacing: 5.5) {
                HStack(spacing: 4.5) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7.5, height: 7.5)

                    Text(store.proxyLaneShortName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if store.quota.totalBytes > 0 {
                        Text(L10n.t(
                            String(format: "%.1f GB", store.quota.remainingGB),
                            String(format: "剩 %.1f GB", store.quota.remainingGB)
                        ))
                        .font(.system(size: L10n.isChinese ? 13.5 : 14.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(2)
                    } else {
                        Text(store.isConnected ? L10n.t("Connected", "已连接") : L10n.t("Offline", "未连接"))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(2)
                    }

                    Spacer(minLength: 4)

                    Text("↑\(formatSpeed(store.uploadSpeedBps)) ↓\(formatSpeed(store.downloadSpeedBps))")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(1)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(nsColor: .separatorColor).opacity(0.38))
                        Capsule()
                            .fill(quotaBarColor)
                            .frame(width: max(6, geo.size.width * min(1, max(0, store.quota.totalBytes > 0 ? store.quota.remainingRatio : (store.isConnected ? 1.0 : 0.0)))))
                    }
                }
                .frame(height: 4.5)

                HStack(spacing: 5) {
                    Text(store.quota.totalBytes > 0
                         ? "\(Int(round(store.quota.remainingRatio * 100)))% · \(store.quota.activeNode)"
                         : store.quota.activeNode)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    if store.isConnected {
                        Button {
                            store.switchToFastestNode()
                        } label: {
                            HStack(spacing: 2.5) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 8.5, weight: .semibold))
                                Text(store.isAutoSelectingFastestNode ? L10n.t("Testing…", "测速…") : L10n.t("Fastest", "切最快"))
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            .foregroundStyle(proxyColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(proxyColor.opacity(0.12))
                            .overlay(Capsule().stroke(proxyColor.opacity(0.35), lineWidth: 0.5))
                            .clipShape(Capsule())
                        }
                        .disabled(store.isAutoSelectingFastestNode || store.isSwitchingProxyNode)
                        .buttonStyle(.plain)
                        .help(L10n.t("Benchmark nodes concurrently and switch to the lowest latency", "并发测速并一键切至最低延迟节点"))
                    }
                    Button {
                        onQuit()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "power")
                                .font(.system(size: 9, weight: .semibold))
                            Text(L10n.t("Quit", "退出"))
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(tileSurface)
                        .overlay(Capsule().stroke(hairlineBorder, lineWidth: 0.5))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("Quit ClashVergeHUD", "退出 ClashVergeHUD"))
                }
            }

            HStack(spacing: 7) {
                if store.settings.enableDedicatedLane {
                    peekLaneTile(
                        symbol: "shield.lefthalf.filled",
                        label: store.dedicatedLaneDisplayName,
                        count: store.dedicatedItems.count,
                        color: dedicatedColor
                    ) {
                        onExpandLane(.dedicated)
                    }
                }

                peekLaneTile(
                    symbol: "globe.asia.australia.fill",
                    label: (store.settings.enableDedicatedLane && store.proxyLaneShortName.count > 7)
                        ? L10n.t("Proxy", "代理")
                        : store.proxyLaneShortName,
                    count: store.proxyItems.count,
                    color: proxyColor
                ) {
                    onExpandLane(.proxy)
                }

                peekLaneTile(
                    symbol: "bolt.horizontal.fill",
                    label: L10n.t("Direct", "直连"),
                    count: store.directItems.count,
                    color: directColor
                ) {
                    onExpandLane(.direct)
                }
            }

            HStack(spacing: 5) {
                if !store.isConnected {
                    Image(systemName: store.isGuardDegraded ? "shield.slash.fill" : "bolt.slash.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(store.isGuardDegraded ? alertRed : .secondary)
                    Text(store.isGuardDegraded
                         ? L10n.t("Guard offline · Clash disconnected", "防护已断 · 未连上 Clash 内核")
                         : L10n.t("Clash core disconnected", "未连接到 Clash 内核"))
                        .font(.system(size: 10.5, weight: store.isGuardDegraded ? .semibold : .medium))
                        .foregroundStyle(store.isGuardDegraded ? alertRed : .secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button(L10n.t("Launch", "启动 Clash")) {
                        store.launchClashVergeApp()
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(store.isGuardDegraded ? .white : proxyColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(store.isGuardDegraded ? alertRed : proxyColor.opacity(0.12))
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                } else if let leak = store.activeLeakItem {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(alertRed)
                    Text(L10n.t("\(leak.appName) leaked · Tap to fix", "\(leak.appName) 走偏 · 点击处理"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(alertRed)
                        .lineLimit(1)
                    Spacer()
                    expandHintLabel
                } else if let failedLabel = store.persistentAutoHealFailureLabel {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(alertRed)
                    Text(L10n.t("Auto-heal failed: \(failedLabel)", "拉回失败：\(failedLabel)"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(alertRed)
                        .lineLimit(1)
                    Spacer()
                    expandHintLabel
                } else if store.settings.enableDedicatedLane && store.settings.enableExitIPDriftCheck && store.isExitIPDrifted {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(alertRed)
                    Text(L10n.t(
                        "Exit IP drifted: \(store.detectedDedicatedExitIP ?? "?")",
                        "出口 IP 漂移：\(store.detectedDedicatedExitIP ?? "?")"
                    ))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(alertRed)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button(store.isProbingExitIP ? "…" : L10n.t("Recheck", "重测")) {
                        store.recheckExitIPNow()
                    }
                    .disabled(store.isProbingExitIP)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(alertRed)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                } else if store.isGuardDegraded {
                    Image(systemName: "shield.slash.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(alertRed)
                    Text(L10n.t("Guard degraded · Mount required", "防护已断 · 规则集未就绪"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(alertRed)
                        .lineLimit(1)
                    Spacer()
                    expandHintLabel
                } else if store.settings.enableDedicatedLane && store.isStaticIPUnhealthy {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(alertRed)
                    Text(L10n.t("\(store.dedicatedLaneDisplayName) unreachable", "\(store.dedicatedLaneDisplayName)暂不可达"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(alertRed)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button(store.isAutoSelectingFastestNode ? L10n.t("Switching…", "切换中…") : L10n.t("Switch", "换中转")) {
                        store.switchToFastestNode()
                    }
                    .disabled(store.isAutoSelectingFastestNode || store.isSwitchingProxyNode)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(alertRed)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                } else if let spike = store.activeSpikeBanner {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(alertOrange)
                    Text(L10n.t("\(spike.appName) 5m +\(formatBytes(spike.bytes))", "\(spike.appName) 5分暴增 \(formatBytes(spike.bytes))"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(alertOrange)
                        .lineLimit(1)
                    Spacer()
                    expandHintLabel
                } else if let qWarn = store.activeQuotaWarningText {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(alertOrange)
                    Text(qWarn)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(alertOrange)
                        .lineLimit(1)
                    Spacer()
                    expandHintLabel
                } else if let heal = store.recentAutoHeal {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(directColor)
                    Text(L10n.t("Auto-healed \(heal.targetLabel)", "已自动拉回 \(heal.targetLabel)"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(directColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    if store.canUndoRecentAutoHeal {
                        Button(L10n.t("Undo", "撤销")) {
                            store.undoRecentAutoHeal()
                        }
                        .disabled(store.isApplyingRuleChange)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plain)
                    }
                    Button {
                        store.dismissRecentAutoHeal()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } else if store.settings.enableDedicatedLane {
                    if store.settings.enableStaticIPHealthCheck, let ms = store.staticIPLatencyMs, ms > 0 {
                        Text(L10n.t("\(store.dedicatedLaneDisplayName) OK · \(ms)ms", "\(store.dedicatedLaneDisplayName)正常 · \(ms)ms"))
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else if store.settings.enableHighRiskGuard {
                        Text(L10n.t("AI Guard active", "高危 AI 通道正常"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(L10n.t("Clash Verge live", "Clash Verge 运行正常"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    expandHintLabel
                } else {
                    Text(L10n.t("Clash Verge live routing", "Clash Verge 实时分流正常"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    expandHintLabel
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .frame(width: 296, height: 158)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.08))
        .contentShape(Rectangle())
        .onTapGesture {
            onExpandAll()
        }
    }

    private var expandHintLabel: some View {
        HStack(spacing: 2) {
            Text(L10n.t("Details", "点击展开详情"))
                .font(.system(size: 10.5, weight: .medium))
            Image(systemName: "chevron.right")
                .font(.system(size: 9.5, weight: .semibold))
        }
        .foregroundStyle(.secondary)
    }

    private func peekLaneTile(symbol: String, label: String, count: Int, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(color)
                    Text(label)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text("\(count)")
                    .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(tileSurface)
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(hairlineBorder, lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
