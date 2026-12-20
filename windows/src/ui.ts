import type {
  AppLanguage,
  HUDSettings,
  HudSnapshot,
  LaneGroupItem,
  ProxyNodeItem,
  ProxyRegion,
  RerouteScope,
  RouteLane,
  RouteSimulationResult,
  RuleOverride
} from "./contracts.ts";
import { DEFAULT_HIGH_RISK_KEYWORDS, defaultHudSettings } from "./contracts.ts";
import type { HudBridge } from "./bridge.ts";
import { extractQueryableHost } from "./demoStore.ts";
import {
  activeQuotaWarningText,
  formatBytes,
  formatDateISO,
  formatRelativeSync,
  formatShortQuota,
  formatSpeed,
  isChineseLanguage,
  isCriticalAlert,
  laneDisplayName,
  localizedTag,
  matchTypeBadge,
  pillAlertLabel,
  quotaRemainingGB,
  quotaRemainingRatio,
  quotaTotalGB,
  regionBadge,
  regionName,
  t
} from "./i18n.ts";
import { iconSvg } from "./icons.ts";
import type { IconName } from "./icons.ts";

export interface UiViewState {
  selectedTab: 0 | 1 | 2;
  isPinned: boolean;
  laneFilter: RouteLane | null;
  searchText: string;
  expandedLanes: Set<RouteLane>;
  expandedDetailIds: Set<string>;
  openRerouteId: string | null;
  rerouteScopeById: Record<string, RerouteScope>;
  rerouteHostById: Record<string, string>;
  isNodePickerExpanded: boolean;
  selectedNodeRegion: ProxyRegion | null;
  confirmingMount: boolean;
  confirmingRulesMount: boolean;
  confirmingRestore: boolean;
  simulation: RouteSimulationResult | null;
  newGuardKeyword: string;
  draftDedicatedLabel: string | null;
  draftExpectedExitIP: string | null;
  draftExitProbeProxy: string | null;
  draftStaticIPStart: string | null;
  draftCustomSocket: string | null;
}

export function createInitialUiState(snap: HudSnapshot): UiViewState {
  let selectedTab: 0 | 1 | 2 = 0;
  let searchText = "";
  let isNodePickerExpanded = false;
  if (snap.demo.enabled) {
    if (snap.demo.initialStage === "rules") selectedTab = 1;
    else if (snap.demo.initialStage === "settings") selectedTab = 2;
    else if (snap.demo.initialStage === "sim") searchText = "api.perplexity.ai";
    else if (snap.demo.initialStage === "nodes") isNodePickerExpanded = true;
  }

  return {
    selectedTab,
    isPinned: snap.demo.enabled ? snap.demo.pinned : false,
    laneFilter: null,
    searchText,
    expandedLanes: new Set(),
    expandedDetailIds: new Set(),
    openRerouteId: null,
    rerouteScopeById: {},
    rerouteHostById: {},
    isNodePickerExpanded,
    selectedNodeRegion: null,
    confirmingMount: false,
    confirmingRulesMount: false,
    confirmingRestore: false,
    simulation: null,
    newGuardKeyword: "",
    draftDedicatedLabel: null,
    draftExpectedExitIP: null,
    draftExitProbeProxy: null,
    draftStaticIPStart: null,
    draftCustomSocket: null
  };
}

export function esc(raw: string): string {
  return raw
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

function laneIcon(lane: RouteLane): IconName {
  if (lane === "dedicated") return "shield";
  if (lane === "proxy") return "globe";
  return "bolt";
}

function statusTone(snap: HudSnapshot): "red" | "orange" | "green" | "muted" {
  if (isCriticalAlert(snap.alertMode)) return "red";
  if (!snap.isConnected) return "muted";
  if (snap.alertMode === "quotaAmber") return "orange";
  return "green";
}

function quotaBarTone(snap: HudSnapshot): "red" | "orange" | "blue" {
  if (snap.quotaGuardStatus.isLowQuota) return "red";
  if (
    snap.quotaGuardStatus.isExpiringSoon ||
    (snap.quota.totalBytes > 0 && quotaRemainingRatio(snap.quota) < 0.25)
  ) {
    return "orange";
  }
  return "blue";
}

function delayTone(ms: number): "green" | "orange" | "red" {
  if (ms <= 0) return "red";
  if (ms < 220) return "green";
  if (ms < 480) return "orange";
  return "red";
}

function filterItems(items: LaneGroupItem[], searchText: string): LaneGroupItem[] {
  const q = searchText.trim().toLowerCase();
  if (!q) return items;
  const host = extractQueryableHost(searchText);
  return items.filter((item) => {
    if (
      item.appName.toLowerCase().includes(q) ||
      item.primaryDomain.toLowerCase().includes(q) ||
      item.matchedRuleHint.toLowerCase().includes(q) ||
      item.domains.some((d) => d.host.toLowerCase().includes(q))
    ) {
      return true;
    }
    if (host) {
      return (
        item.primaryDomain.toLowerCase().includes(host) ||
        item.domains.some((d) => d.host.toLowerCase().includes(host))
      );
    }
    return false;
  });
}

function formatRuleLine(rule: RuleOverride): string {
  switch (rule.matchType) {
    case "domain":
      return `DOMAIN,${rule.value}`;
    case "domainSuffix":
      return `DOMAIN-SUFFIX,${rule.value}`;
    case "ipCIDR":
      return `IP-CIDR,${rule.value},no-resolve`;
    case "processName":
      return `PROCESS-NAME,${rule.value}`;
    case "processPathRegex":
      return `PROCESS-PATH-REGEX,${rule.value}`;
  }
}

export function renderEdgePillHtml(snap: HudSnapshot, isZh: boolean): string {
  const mode = snap.alertMode;
  const dotCls = isCriticalAlert(mode)
    ? "dot-red"
    : mode === "quotaAmber"
      ? "dot-orange"
      : snap.isConnected
        ? "dot-green"
        : "dot-muted";
  const alertText = pillAlertLabel(mode, isZh);

  let contentHtml: string;
  if (mode === "leakRed") {
    contentHtml = `${iconSvg("shieldAlert", 11, "tone-red")}<span class="pill-text tone-red bold">${esc(alertText ?? "Leak")}</span>`;
  } else if (mode === "ipDriftRed") {
    contentHtml = `${iconSvg("alertTriangle", 10.5, "tone-red")}<span class="pill-text tone-red bold compact">${esc(alertText ?? "IP Drift")}</span>`;
  } else if (mode === "guardDegradedRed") {
    contentHtml = `${iconSvg("shieldSlash", 10.5, "tone-red")}<span class="pill-text tone-red bold compact">${esc(alertText ?? "Guard Off")}</span>`;
  } else if (mode === "staticDownRed") {
    contentHtml = `${iconSvg("wifiAlert", 10.5, "tone-red")}<span class="pill-text tone-red bold">${esc(alertText ?? "Down")}</span>`;
  } else {
    const shortQuota = formatShortQuota(snap.quota, snap.isConnected);
    contentHtml = `${iconSvg("shield", 11, "pill-brand-shield")}<span class="pill-text tabular">${esc(shortQuota)}</span>`;
  }

  const quietCls = snap.settings.quietEdgePeekingMode && mode === "none" ? " is-quiet" : "";
  const critCls = isCriticalAlert(mode) ? " is-critical" : "";
  return `
    <div class="stage-pill${quietCls}${critCls}" data-stage="pill" data-action="pill-click" title="${esc(t(isZh, "Hover to peek · Click to open · Drag to dock", "悬停速览 · 点击展开 · 拖动贴边"))}">
      <span class="status-dot ${dotCls}"></span>
      ${contentHtml}
    </div>
  `;
}

export function renderPeekCardHtml(snap: HudSnapshot, isZh: boolean): string {
  const ratio = snap.quota.totalBytes > 0 ? quotaRemainingRatio(snap.quota) : snap.isConnected ? 1 : 0;
  const pct = Math.round(ratio * 100);
  const dotCls = `dot-${statusTone(snap)}`;
  const barCls = `bar-${quotaBarTone(snap)}`;
  const proxyName = laneDisplayName(snap, "proxy", isZh);
  const dedName = laneDisplayName(snap, "dedicated", isZh);
  const quotaMain =
    snap.quota.totalBytes > 0
      ? t(
          isZh,
          `${quotaRemainingGB(snap.quota).toFixed(1)} GB`,
          `剩 ${quotaRemainingGB(snap.quota).toFixed(1)} GB`
        )
      : snap.isConnected
        ? t(isZh, "Connected", "已连接")
        : t(isZh, "Offline", "未连接");
  const nodeMeta =
    snap.quota.totalBytes > 0 ? `${pct}% · ${snap.quota.activeNode}` : snap.quota.activeNode;

  const tiles: string[] = [];
  if (snap.settings.enableDedicatedLane) {
    tiles.push(`
      <button class="peek-tile" data-action="expand-lane" data-lane="dedicated">
        <div class="peek-tile-head">${iconSvg("shield", 10.5, "tone-dedicated")}<span class="truncate">${esc(dedName)}</span></div>
        <div class="peek-tile-count tabular">${snap.dedicatedItems.length}</div>
      </button>
    `);
  }
  const tileProxyLabel =
    snap.settings.enableDedicatedLane && proxyName.length > 7
      ? t(isZh, "Proxy", "代理")
      : proxyName;
  tiles.push(`
    <button class="peek-tile" data-action="expand-lane" data-lane="proxy">
      <div class="peek-tile-head">${iconSvg("globe", 10.5, "tone-proxy")}<span class="truncate">${esc(tileProxyLabel)}</span></div>
      <div class="peek-tile-count tabular">${snap.proxyItems.length}</div>
    </button>
  `);
  tiles.push(`
    <button class="peek-tile" data-action="expand-lane" data-lane="direct">
      <div class="peek-tile-head">${iconSvg("bolt", 10.5, "tone-direct")}<span class="truncate">${esc(t(isZh, "Direct", "直连"))}</span></div>
      <div class="peek-tile-count tabular">${snap.directItems.length}</div>
    </button>
  `);

  const expandHint = `<span class="peek-expand-hint">${esc(t(isZh, "Details", "点击展开详情"))}${iconSvg("chevronRight", 10)}</span>`;
  const qWarn = activeQuotaWarningText(snap, isZh);

  let bottomHtml: string;
  if (!snap.isConnected) {
    bottomHtml = `
      ${iconSvg(snap.isGuardDegraded ? "shieldSlash" : "boltSlash", 11, snap.isGuardDegraded ? "tone-red" : "tone-muted")}
      <span class="peek-status-text truncate ${snap.isGuardDegraded ? "tone-red bold" : "tone-muted"}">${esc(
        snap.isGuardDegraded
          ? t(isZh, "Guard offline · Clash disconnected", "防护已断 · 未连上 Clash 内核")
          : t(isZh, "Clash core disconnected", "未连接到 Clash 内核")
      )}</span>
      <button class="pill-btn ${snap.isGuardDegraded ? "btn-red" : "btn-blue-soft"}" data-action="launch-clash">${esc(t(isZh, "Launch", "启动 Clash"))}</button>
    `;
  } else if (snap.activeLeakItem) {
    bottomHtml = `
      ${iconSvg("shieldAlert", 11, "tone-red")}
      <span class="peek-status-text truncate tone-red bold">${esc(
        t(
          isZh,
          `${snap.activeLeakItem.appName} leaked · Tap to fix`,
          `${snap.activeLeakItem.appName} 走偏 · 点击处理`
        )
      )}</span>
      ${expandHint}
    `;
  } else if (snap.persistentAutoHealFailureLabel) {
    bottomHtml = `
      ${iconSvg("shieldAlert", 11, "tone-red")}
      <span class="peek-status-text truncate tone-red bold">${esc(
        t(
          isZh,
          `Auto-heal failed: ${snap.persistentAutoHealFailureLabel}`,
          `拉回失败：${snap.persistentAutoHealFailureLabel}`
        )
      )}</span>
      ${expandHint}
    `;
  } else if (snap.settings.enableDedicatedLane && snap.settings.enableExitIPDriftCheck && snap.isExitIpDrifted) {
    bottomHtml = `
      ${iconSvg("alertTriangle", 11, "tone-red")}
      <span class="peek-status-text truncate tone-red bold">${esc(
        t(
          isZh,
          `Exit IP drifted: ${snap.detectedDedicatedExitIp ?? "?"}`,
          `出口 IP 漂移：${snap.detectedDedicatedExitIp ?? "?"}`
        )
      )}</span>
      <button class="pill-btn btn-red" data-action="recheck-exit-ip" ${snap.isProbingExitIp ? "disabled" : ""}>${esc(
        snap.isProbingExitIp ? "…" : t(isZh, "Recheck", "重测")
      )}</button>
    `;
  } else if (snap.isGuardDegraded) {
    bottomHtml = `
      ${iconSvg("shieldSlash", 11, "tone-red")}
      <span class="peek-status-text truncate tone-red bold">${esc(
        t(isZh, "Guard degraded · Mount required", "防护已断 · 规则集未就绪")
      )}</span>
      ${expandHint}
    `;
  } else if (snap.settings.enableDedicatedLane && snap.isStaticIpUnhealthy) {
    bottomHtml = `
      ${iconSvg("wifiAlert", 11, "tone-red")}
      <span class="peek-status-text truncate tone-red bold">${esc(
        t(isZh, `${dedName} unreachable`, `${dedName}暂不可达`)
      )}</span>
      <button class="pill-btn btn-red" data-action="fastest-node" ${snap.isAutoSelectingFastestNode ? "disabled" : ""}>${esc(
        snap.isAutoSelectingFastestNode ? t(isZh, "Switching…", "切换中…") : t(isZh, "Switch", "换中转")
      )}</button>
    `;
  } else if (snap.activeSpikeBanner) {
    bottomHtml = `
      ${iconSvg("flame", 11, "tone-orange")}
      <span class="peek-status-text truncate tone-orange bold">${esc(
        t(
          isZh,
          `${snap.activeSpikeBanner.appName} 5m +${formatBytes(snap.activeSpikeBanner.bytes)}`,
          `${snap.activeSpikeBanner.appName} 5分暴增 ${formatBytes(snap.activeSpikeBanner.bytes)}`
        )
      )}</span>
      ${expandHint}
    `;
  } else if (qWarn) {
    bottomHtml = `
      ${iconSvg("alertTriangle", 11, "tone-orange")}
      <span class="peek-status-text truncate tone-orange">${esc(qWarn)}</span>
      ${expandHint}
    `;
  } else if (snap.recentAutoHeal) {
    bottomHtml = `
      ${iconSvg("shieldCheck", 11, "tone-direct")}
      <span class="peek-status-text truncate tone-direct">${esc(
        t(isZh, `Auto-healed ${snap.recentAutoHeal.targetLabel}`, `已自动拉回 ${snap.recentAutoHeal.targetLabel}`)
      )}</span>
      ${
        snap.recentAutoHeal.canUndo
          ? `<button class="link-btn" data-action="undo-rule">${esc(t(isZh, "Undo", "撤销"))}</button>`
          : ""
      }
      <button class="icon-mini-btn" data-action="dismiss-auto-heal" aria-label="Dismiss">${iconSvg("xmark", 9)}</button>
    `;
  } else {
    const okMsg = snap.settings.enableDedicatedLane
      ? snap.settings.enableStaticIPHealthCheck && snap.staticIpLatencyMs && snap.staticIpLatencyMs > 0
        ? t(isZh, `${dedName} OK · ${snap.staticIpLatencyMs}ms`, `${dedName}正常 · ${snap.staticIpLatencyMs}ms`)
        : snap.settings.enableHighRiskGuard
          ? t(isZh, "AI Guard active", "高危 AI 通道正常")
          : t(isZh, "Clash Verge live", "Clash Verge 运行正常")
      : t(isZh, "Clash Verge live routing", "Clash Verge 实时分流正常");
    bottomHtml = `
      <span class="peek-status-text truncate tone-muted tabular">${esc(okMsg)}</span>
      ${expandHint}
    `;
  }

  return `
    <div class="stage-peek" data-stage="peek" data-action="expand-drawer">
      <div class="drag-pill-bar" data-drag-handle="1" title="${esc(t(isZh, "Drag to reposition HUD dock", "按住拖动调整停靠位置"))}">
        <span class="drag-pill-knob"></span>
      </div>
      <div class="peek-summary">
        <div class="peek-top-row">
          <span class="status-dot ${dotCls}"></span>
          <span class="peek-profile truncate">${esc(proxyName)}</span>
          <span class="peek-quota tabular">${esc(quotaMain)}</span>
          <span class="spacer"></span>
          <span class="peek-speed mono tabular">↑${esc(formatSpeed(snap.uploadSpeedBps))} ↓${esc(formatSpeed(snap.downloadSpeedBps))}</span>
        </div>
        <div class="progress-track"><div class="progress-fill ${barCls}" style="width:${Math.max(4, Math.round(ratio * 100))}%"></div></div>
        <div class="peek-sub-row">
          <span class="peek-node truncate tabular">${esc(nodeMeta)}</span>
          <span class="spacer"></span>
          ${
            snap.isConnected
              ? `<button class="pill-btn btn-blue-soft" data-action="fastest-node" ${snap.isAutoSelectingFastestNode || snap.isSwitchingProxyNode ? "disabled" : ""}>${iconSvg("bolt", 9)}${esc(
                  snap.isAutoSelectingFastestNode ? t(isZh, "Testing…", "测速…") : t(isZh, "Fastest", "切最快")
                )}</button>`
              : ""
          }
          <button class="pill-btn btn-surface" data-action="quit-app">${iconSvg("power", 9)}${esc(t(isZh, "Quit", "退出"))}</button>
        </div>
      </div>
      <div class="peek-tiles">${tiles.join("")}</div>
      <div class="peek-bottom-row">${bottomHtml}</div>
    </div>
  `;
}

function renderDrawerHeader(snap: HudSnapshot, ui: UiViewState, isZh: boolean): string {
  const ratio = snap.quota.totalBytes > 0 ? quotaRemainingRatio(snap.quota) : snap.isConnected ? 1 : 0;
  const pct = Math.round(ratio * 100);
  const dotCls = `dot-${statusTone(snap)}`;
  const barCls = `bar-${quotaBarTone(snap)}`;
  const proxyName = laneDisplayName(snap, "proxy", isZh);

  let metaSummary: string;
  if (snap.quota.totalBytes > 0) {
    const parts: string[] = [`${pct}%`];
    if (snap.quota.expireTimestamp) {
      const ds = formatDateISO(snap.quota.expireTimestamp);
      parts.push(t(isZh, `Exp ${ds}`, `到期 ${ds}`));
    }
    if (snap.quota.lastSyncTimestamp) {
      parts.push(formatRelativeSync(snap.quota.lastSyncTimestamp, isZh));
    }
    metaSummary = parts.join(" · ");
  } else {
    metaSummary = snap.mainSelectorGroupName || "Clash Verge Rev";
  }

  return `
    <header class="drawer-header" data-drag-handle="1">
      <div class="drawer-header-top">
        <span class="status-dot ${dotCls}"></span>
        <span class="header-profile truncate">${esc(proxyName)}</span>
        ${
          snap.quota.totalBytes > 0
            ? `<span class="header-quota tabular">${esc(
                t(
                  isZh,
                  `${quotaRemainingGB(snap.quota).toFixed(1)} GB`,
                  `剩 ${quotaRemainingGB(snap.quota).toFixed(1)} GB`
                )
              )}</span>
               <span class="header-total tabular">/ ${quotaTotalGB(snap.quota).toFixed(1)} GB</span>`
            : `<span class="header-quota truncate">${esc(
                snap.isConnected ? snap.quota.activeNode : t(isZh, "Disconnected", "未连接")
              )}</span>`
        }
        <span class="spacer"></span>
        ${
          snap.hasSubscriptionUrl
            ? `<button class="surface-btn icon-only" data-action="refresh-quota" title="${esc(
                t(isZh, "Refresh subscription quota (HEAD request)", "刷新订阅精确余量（HEAD 请求，不断网）")
              )}">${iconSvg("refresh", 12, snap.isRefreshingQuota ? "spin" : "")}</button>`
            : ""
        }
        <button class="surface-btn icon-only ${ui.isPinned ? "is-accent" : ""}" data-action="toggle-pin" title="${esc(
          ui.isPinned
            ? t(isZh, "Pinned (auto-collapse paused)", "已钉住（暂停自动收起）")
            : t(isZh, "Pin drawer open", "钉住面板（暂停自动收起）")
        )}">${iconSvg(ui.isPinned ? "pinFilled" : "pin", 12)}</button>
        <button class="surface-btn" data-action="collapse-pill" title="${esc(
          t(isZh, "Collapse to edge pill (Alt+Shift+G or Esc)", "收起到屏幕边缘胶囊（Alt+Shift+G 或 Esc）")
        )}">${esc(t(isZh, "Hide", "收起"))}</button>
      </div>
      <div class="progress-track lg"><div class="progress-fill ${barCls}" style="width:${Math.max(4, pct)}%"></div></div>
      <div class="drawer-header-meta">
        <span class="truncate tabular">${esc(metaSummary)}</span>
        <span class="spacer"></span>
        <span class="mono tabular speed-pair">↑ ${esc(formatSpeed(snap.uploadSpeedBps))} &nbsp; ↓ ${esc(formatSpeed(snap.downloadSpeedBps))}</span>
      </div>
    </header>
  `;
}

function renderAlertBanner(snap: HudSnapshot, isZh: boolean): string {
  const dedName = laneDisplayName(snap, "dedicated", isZh);
  if (snap.activeLeakItem) {
    const leak = snap.activeLeakItem;
    return `
      <div class="alert-banner tone-bg-red">
        ${iconSvg("shieldAlert", 15, "tone-red")}
        <div class="banner-copy">
          <div class="banner-title">${esc(t(isZh, "AI Route Leak Alert", "高危 AI 走偏告警"))}</div>
          <div class="banner-sub truncate">${esc(
            t(
              isZh,
              `${leak.appName} via ${leak.exitNode}, bypassing ${dedName}`,
              `${leak.appName} 走了 ${leak.exitNode}，未进${dedName}`
            )
          )}</div>
        </div>
        <button class="solid-btn btn-red" data-action="quick-pullback" data-item-id="${esc(leak.id)}" ${snap.isApplyingRuleChange ? "disabled" : ""}>${esc(t(isZh, "Pull Back", "拉回专属"))}</button>
      </div>
    `;
  }
  if (snap.persistentAutoHealFailureLabel) {
    return `
      <div class="alert-banner tone-bg-red">
        ${iconSvg("shieldAlert", 15, "tone-red")}
        <div class="banner-copy">
          <div class="banner-title">${esc(t(isZh, "AI Auto-Heal Exhausted", "高危 AI 连续自动拉回失败"))}</div>
          <div class="banner-sub truncate">${esc(
            t(
              isZh,
              `${snap.persistentAutoHealFailureLabel} still leaked after 3 retries`,
              `${snap.persistentAutoHealFailureLabel} 重试 3 次仍走偏，请检查分流规则`
            )
          )}</div>
        </div>
        <button class="solid-btn btn-red" data-action="switch-tab" data-tab="1">${esc(t(isZh, "Rules", "查规则"))}</button>
      </div>
    `;
  }
  if (snap.settings.enableDedicatedLane && snap.settings.enableExitIPDriftCheck && snap.isExitIpDrifted) {
    return `
      <div class="alert-banner tone-bg-red">
        ${iconSvg("alertTriangle", 15, "tone-red")}
        <div class="banner-copy">
          <div class="banner-title">${esc(t(isZh, `${dedName} Exit IP Drifted`, `${dedName}出口 IP 发生漂移`))}</div>
          <div class="banner-sub mono truncate">${esc(
            t(
              isZh,
              `Got ${snap.detectedDedicatedExitIp ?? "?"} (expected ${snap.settings.expectedDedicatedExitIP})`,
              `实测 ${snap.detectedDedicatedExitIp ?? "?"}（期望 ${snap.settings.expectedDedicatedExitIP}）`
            )
          )}</div>
        </div>
        <button class="solid-btn btn-red" data-action="recheck-exit-ip" ${snap.isProbingExitIp ? "disabled" : ""}>${esc(
          snap.isProbingExitIp ? "…" : t(isZh, "Recheck", "立即重测")
        )}</button>
      </div>
    `;
  }
  if (snap.isGuardDegraded) {
    return `
      <div class="alert-banner tone-bg-red">
        ${iconSvg("shieldSlash", 15, "tone-red")}
        <div class="banner-copy">
          <div class="banner-title">${esc(t(isZh, "AI Guard Degraded", "高危守卫已降级"))}</div>
          <div class="banner-sub truncate">${esc(
            snap.guardDegradedSummary ?? t(isZh, "Guard inactive", "守卫未处于就绪状态")
          )}</div>
        </div>
        ${
          !snap.isConnected
            ? `<button class="solid-btn btn-red" data-action="launch-clash">${esc(t(isZh, "Launch", "启动 Clash"))}</button>`
            : `<button class="solid-btn btn-red" data-action="refresh-mount">${esc(t(isZh, "Check", "检测"))}</button>`
        }
      </div>
    `;
  }
  if (snap.settings.enableDedicatedLane && snap.isStaticIpUnhealthy) {
    return `
      <div class="alert-banner tone-bg-red">
        ${iconSvg("wifiAlert", 15, "tone-red")}
        <div class="banner-copy">
          <div class="banner-title">${esc(t(isZh, `${dedName} Unreachable`, `${dedName}连通异常`))}</div>
          <div class="banner-sub truncate">${esc(
            t(isZh, "Timed out twice in a row — try switching relay", "连续 2 次检测超时，可尝试切最快中转节点")
          )}</div>
        </div>
        <button class="solid-btn btn-red" data-action="fastest-node" ${snap.isAutoSelectingFastestNode ? "disabled" : ""}>${esc(
          snap.isAutoSelectingFastestNode ? t(isZh, "Testing…", "测速中…") : t(isZh, "Fastest", "换最快中转")
        )}</button>
        <button class="ghost-btn" data-action="recheck-static-health" ${snap.isProbingStaticIpHealth ? "disabled" : ""}>${esc(
          snap.isProbingStaticIpHealth ? "…" : t(isZh, "Retry", "重测")
        )}</button>
      </div>
    `;
  }
  if (snap.activeSpikeBanner) {
    return `
      <div class="alert-banner tone-bg-orange">
        ${iconSvg("flame", 15, "tone-orange")}
        <div class="banner-copy">
          <div class="banner-title">${esc(t(isZh, "5-Min Proxy Traffic Spike", "5 分钟代理流量暴增提醒"))}</div>
          <div class="banner-sub truncate">${esc(
            t(
              isZh,
              `${snap.activeSpikeBanner.appName} consumed ${formatBytes(snap.activeSpikeBanner.bytes)} in 5 min`,
              `${snap.activeSpikeBanner.appName} 近 5 分钟已走代理 ${formatBytes(snap.activeSpikeBanner.bytes)}`
            )
          )}</div>
        </div>
        <button class="surface-btn" data-action="locate-spike" data-app="${esc(snap.activeSpikeBanner.appName)}">${esc(t(isZh, "Locate", "定位"))}</button>
      </div>
    `;
  }
  const qWarn = activeQuotaWarningText(snap, isZh);
  if (qWarn) {
    return `
      <div class="alert-banner tone-bg-orange compact">
        ${iconSvg("alertTriangle", 13, "tone-orange")}
        <div class="banner-copy"><div class="banner-title truncate">${esc(qWarn)}</div></div>
        <button class="ghost-btn tone-orange" data-action="refresh-quota">${esc(t(isZh, "Sync", "对账"))}</button>
      </div>
    `;
  }
  return "";
}

function renderMountBanner(snap: HudSnapshot, ui: UiViewState, isZh: boolean): string {
  if (snap.mountStatus === "ready" || !snap.isConnected || ui.selectedTab === 2) return "";
  if (snap.mountStatus === "mountedPendingReload") {
    return `
      <div class="alert-banner tone-bg-orange">
        ${iconSvg("refresh", 14, "tone-orange")}
        <div class="banner-copy">
          <div class="banner-title">${esc(t(isZh, "Final step: Reload profile once in Clash Verge", "还差最后一步：去 Clash Verge 点一下「刷新」"))}</div>
          <div class="banner-sub">${esc(t(isZh, "Script mounted safely. Reload once to activate millisecond hot-rerouting.", "增强脚本已备份并挂载，在 Clash Verge 刷新配置一次即可毫秒热生效"))}</div>
        </div>
        <button class="surface-btn" data-action="refresh-mount">${esc(t(isZh, "Check", "检测"))}</button>
      </div>
    `;
  }
  return `
    <div class="mount-banner">
      <div class="mount-banner-row">
        ${iconSvg("sliders", 14, "tone-proxy")}
        <div class="banner-copy">
          <div class="banner-title">${esc(t(isZh, "Enable One-Click Hot Rerouting", "启用一键热改分流"))}</div>
          <div class="banner-sub">${esc(
            snap.activeScriptIsGlobalFallback
              ? t(isZh, "Mounts loopback rule-providers into global Script.js (backed up, reversible).", "向 Clash Verge 全局 Script.js 挂载本机规则集（先备份原件，可随时还原）")
              : t(isZh, "Mounts loopback rule-providers into your enhance script (backed up, reversible).", "向 Clash 增强脚本挂载本机规则集（先备份原件，可随时一键还原）")
          )}</div>
        </div>
        ${
          !ui.confirmingMount
            ? `<button class="solid-btn btn-blue" data-action="ask-mount">${esc(t(isZh, "Enable", "启用"))}</button>`
            : ""
        }
      </div>
      ${
        ui.confirmingMount
          ? `<div class="confirm-strip">
               <span>${esc(t(isZh, "Backs up script and dry-runs JS before writing:", "将自动备份原脚本并做 JS 沙箱校验后写入："))}</span>
               <span class="spacer"></span>
               <button class="ghost-btn" data-action="cancel-mount">${esc(t(isZh, "Cancel", "取消"))}</button>
               <button class="solid-btn btn-blue" data-action="confirm-mount" ${snap.isApplyingRuleChange ? "disabled" : ""}>${esc(
                 snap.isApplyingRuleChange ? t(isZh, "Mounting…", "挂载中…") : t(isZh, "Confirm", "确认挂载")
               )}</button>
             </div>`
          : ""
      }
    </div>
  `;
}

function renderToolbar(snap: HudSnapshot, ui: UiViewState, isZh: boolean): string {
  return `
    <div class="drawer-toolbar">
      <div class="segmented" role="tablist">
        <button class="seg-btn ${ui.selectedTab === 0 ? "active" : ""}" data-action="switch-tab" data-tab="0" role="tab">${esc(t(isZh, "Live", "实时"))}</button>
        <button class="seg-btn ${ui.selectedTab === 1 ? "active" : ""}" data-action="switch-tab" data-tab="1" role="tab">${esc(t(isZh, `Rules (${snap.totalRulesCount})`, `规则 (${snap.totalRulesCount})`))}</button>
        <button class="seg-btn ${ui.selectedTab === 2 ? "active" : ""}" data-action="switch-tab" data-tab="2" role="tab">${esc(t(isZh, "Settings", "设置"))}</button>
      </div>
      <div class="search-box">
        ${iconSvg("search", 12, "tone-muted")}
        <input id="hud-search-input" class="search-input" type="text" value="${esc(ui.searchText)}" placeholder="${esc(t(isZh, "Filter or test domain…", "搜软件或输入域名试算…"))}" />
        ${
          ui.searchText
            ? `<button class="icon-mini-btn" data-action="clear-search" aria-label="Clear">${iconSvg("xmark", 11)}</button>`
            : ""
        }
      </div>
    </div>
  `;
}

function renderRouteSimulationCard(snap: HudSnapshot, sim: RouteSimulationResult, isZh: boolean): string {
  const tone = sim.isRejected
    ? "red"
    : sim.predictedLane === "dedicated"
      ? "dedicated"
      : sim.predictedLane === "direct"
        ? "direct"
        : "proxy";
  const badgeText = sim.isRejected
    ? t(isZh, "Blocked (REJECT)", "已拦截 (REJECT)")
    : laneDisplayName(snap, sim.predictedLane ?? "proxy", isZh);
  const badgeIcon: IconName = sim.isRejected ? "shieldSlash" : laneIcon(sim.predictedLane ?? "proxy");

  return `
    <section class="sim-card border-${tone}">
      <div class="sim-head">
        ${iconSvg("compass", 12, `tone-${tone}`)}
        <span class="sim-title">${esc(t(isZh, "Route Simulator", "未连接域名试算"))}</span>
        <span class="spacer"></span>
        <span class="lane-badge badge-${tone}">${iconSvg(badgeIcon, 10)}${esc(badgeText)}</span>
      </div>
      <div class="sim-host mono truncate">${esc(sim.queriedHost)}</div>
      <div class="sim-meta">
        <div>${esc(t(isZh, `Chain: ${sim.proxyChain.join(" → ")}`, `预计链路：${sim.proxyChain.join(" → ")}`))}</div>
        <div class="tone-muted">${esc(t(isZh, `Rule: ${sim.matchedRuleText} · ${sim.ruleSourceLabel}`, `命中规则：${sim.matchedRuleText} · ${sim.ruleSourceLabel}`))}</div>
        ${sim.notes.map((n) => `<div class="sim-note">• ${esc(n)}</div>`).join("")}
      </div>
      ${
        !sim.canPresetRule
          ? `<div class="sim-footer-note">${iconSvg("info", 11)}<span>${esc(
              sim.cannotPresetReason ?? t(isZh, "This address bypasses Clash routing rules.", "该地址绕开 Clash 规则引擎，无需预设分流。")
            )}</span></div>`
          : snap.mountStatus === "ready"
            ? `<div class="sim-preset-row">
                 <span class="tone-muted">${esc(t(isZh, "Preset:", "直接预设："))}</span>
                 ${
                   snap.settings.enableDedicatedLane
                     ? `<button class="lane-pick-btn ${sim.existingOverride?.lane === "dedicated" ? "active-dedicated" : ""}" data-action="preset-sim" data-host="${esc(sim.queriedHost)}" data-lane="dedicated" ${snap.isApplyingRuleChange ? "disabled" : ""}>${iconSvg("shield", 10, "tone-dedicated")}<span>${esc(laneDisplayName(snap, "dedicated", isZh))}</span></button>`
                     : ""
                 }
                 <button class="lane-pick-btn ${sim.existingOverride?.lane === "proxy" ? "active-proxy" : ""}" data-action="preset-sim" data-host="${esc(sim.queriedHost)}" data-lane="proxy" ${snap.isApplyingRuleChange ? "disabled" : ""}>${iconSvg("globe", 10, "tone-proxy")}<span>${esc(laneDisplayName(snap, "proxy", isZh))}</span></button>
                 <button class="lane-pick-btn ${sim.existingOverride?.lane === "direct" ? "active-direct" : ""}" data-action="preset-sim" data-host="${esc(sim.queriedHost)}" data-lane="direct" ${snap.isApplyingRuleChange ? "disabled" : ""}>${iconSvg("bolt", 10, "tone-direct")}<span>${esc(t(isZh, "Direct", "直连"))}</span></button>
               </div>`
            : ""
      }
    </section>
  `;
}

function renderNodePickerCard(snap: HudSnapshot, ui: UiViewState, isZh: boolean): string {
  const displayed: ProxyNodeItem[] = ui.selectedNodeRegion
    ? snap.proxyNodes.filter((n) => n.region === ui.selectedNodeRegion || n.isCurrent)
    : snap.proxyNodes;

  const regionChips = [
    `<button class="scope-chip ${ui.selectedNodeRegion === null ? "active" : ""}" data-action="select-region" data-region="">${esc(
      t(isZh, `All (${snap.proxyNodes.length})`, `全部 (${snap.proxyNodes.length})`)
    )}</button>`,
    ...snap.availableRegions.map(
      (reg) =>
        `<button class="scope-chip ${ui.selectedNodeRegion === reg ? "active" : ""}" data-action="select-region" data-region="${reg}">${regionBadge(reg)} ${esc(regionName(reg, isZh))}</button>`
    )
  ].join("");

  const rowsHtml =
    displayed.length === 0
      ? `<div class="empty-hint">${esc(t(isZh, "Loading proxy nodes from Clash Verge…", "正在从 Clash Verge 读取可用节点…"))}</div>`
      : displayed
          .map((node) => {
            const delayText = node.isTesting
              ? t(isZh, "Ping…", "测速…")
              : node.delayMs === null
                ? t(isZh, "Ping", "测速")
                : node.delayMs <= 0
                  ? t(isZh, "Timeout", "超时")
                  : `${node.delayMs} ms`;
            const delayCls =
              node.isTesting || node.delayMs === null ? "tone-muted" : `tone-${delayTone(node.delayMs)}`;
            return `
              <div class="node-row ${node.isCurrent ? "is-current" : ""}">
                <button class="node-select-btn" data-action="select-node" data-node="${esc(node.name)}" ${snap.isSwitchingProxyNode || snap.isAutoSelectingFastestNode ? "disabled" : ""}>
                  ${iconSvg(node.isCurrent ? "checkCircle" : "circle", 12, node.isCurrent ? "tone-proxy" : "tone-muted")}
                  <span class="truncate ${node.isCurrent ? "bold" : ""}">${esc(node.name)}</span>
                  ${node.isCurrent ? `<span class="mini-tag tag-blue">${esc(t(isZh, "Active", "当前"))}</span>` : ""}
                </button>
                <button class="delay-btn mono tabular ${delayCls}" data-action="ping-node" data-node="${esc(node.name)}" ${node.isTesting ? "disabled" : ""}>${esc(delayText)}</button>
              </div>
            `;
          })
          .join("");

  return `
    <div class="node-picker-card">
      <div class="node-picker-toolbar">
        <div class="region-strip">${regionChips}</div>
        <button class="solid-btn btn-blue" data-action="fastest-node" ${snap.isAutoSelectingFastestNode || snap.isSwitchingProxyNode || displayed.length === 0 ? "disabled" : ""}>${iconSvg("wand", 10)}${esc(
          snap.isAutoSelectingFastestNode ? t(isZh, "Testing…", "选最快…") : t(isZh, "Fastest", "切最快")
        )}</button>
        <button class="pill-btn btn-blue-soft" data-action="ping-region" ${snap.isBatchTestingDelays || displayed.length === 0 ? "disabled" : ""}>${iconSvg("bolt", 10)}${esc(
          snap.isBatchTestingDelays ? t(isZh, "Testing…", "测速中…") : t(isZh, "Ping", "测速")
        )}</button>
        <button class="icon-mini-btn" data-action="toggle-node-picker" aria-label="Close">${iconSvg("xmark", 10)}</button>
      </div>
      <div class="node-list-scroll">${rowsHtml}</div>
    </div>
  `;
}

function renderConnectionRow(snap: HudSnapshot, ui: UiViewState, item: LaneGroupItem, isZh: boolean): string {
  const isDetailOpen = ui.expandedDetailIds.has(item.id);
  const isRerouteOpen = ui.openRerouteId === item.id;
  const scope: RerouteScope = ui.rerouteScopeById[item.id] ?? "domain";
  const selectedHost = ui.rerouteHostById[item.id] ?? item.primaryDomain;
  const tagCls = item.isLeak
    ? "tag-red"
    : item.spikeBytesInWindow > 0 || item.isShortLivedOnly
      ? "tag-orange"
      : item.tag === "HUD Rule"
        ? "tag-green"
        : item.isFallback
          ? "tag-blue"
          : "tag-neutral";

  const hostSummary =
    item.domains.length > 1
      ? t(
          isZh,
          `${item.primaryDomain} +${item.domains.length - 1} ${item.domains.length === 2 ? "host" : "hosts"}`,
          `${item.primaryDomain} 等 ${item.domains.length} 个地址`
        )
      : item.primaryDomain;

  const baseApp = item.appName.split(" · ")[0] ?? item.appName;
  const avatarText = baseApp.slice(0, 1).toUpperCase() || "•";

  return `
    <div class="conn-card ${item.isLeak ? "is-leak" : ""}">
      <div class="conn-main">
        <div class="app-avatar avatar-${item.lane}">${esc(avatarText)}</div>
        <div class="conn-info" data-action="toggle-detail" data-item-id="${esc(item.id)}">
          <div class="conn-title-row">
            <span class="conn-app truncate">${esc(item.appName)}</span>
            ${item.isCurrentApp ? `<span class="mini-tag tag-blue">${esc(t(isZh, "Active", "刚在用"))}</span>` : ""}
            <span class="mini-tag ${tagCls}">${esc(localizedTag(item.tag, isZh))}</span>
          </div>
          <div class="conn-host-row">
            ${iconSvg(isDetailOpen ? "chevronDown" : "chevronRight", 9, "tone-muted")}
            <span class="mono truncate">${esc(hostSummary)}</span>
          </div>
        </div>
        <div class="conn-stats tabular">
          <div class="mono">${esc(formatBytes(item.totalBytes))}</div>
          ${item.activeCount > 0 ? `<div class="tone-muted">${esc(t(isZh, `${item.activeCount} live`, `${item.activeCount} 活跃`))}</div>` : ""}
        </div>
        <button class="${item.isLeak ? "solid-btn btn-red" : "surface-btn"}" data-action="toggle-reroute" data-item-id="${esc(item.id)}">${esc(
          item.isLeak ? t(isZh, "Fix", "拉回") : t(isZh, "Route", "改分流")
        )}</button>
      </div>
      ${
        isDetailOpen
          ? `<div class="conn-details">
               ${item.domains
                 .slice(0, 8)
                 .map(
                   (d) => `
                   <div class="domain-detail-row">
                     <div class="domain-detail-top">
                       <span class="mono truncate">${esc(d.host)}</span>
                       <span class="tone-muted">${esc(d.activeCount > 0 ? t(isZh, `${d.activeCount} live`, `${d.activeCount} 活跃`) : t(isZh, "Recent", "最近连接"))}</span>
                     </div>
                     <div class="domain-detail-rule truncate tone-muted">${esc(d.ruleSummary)}</div>
                   </div>`
                 )
                 .join("")}
             </div>`
          : ""
      }
      ${
        isRerouteOpen
          ? `<div class="reroute-panel">
               <div class="reroute-scope-row">
                 <span class="tone-muted">${esc(t(isZh, "Scope", "范围"))}</span>
                 <button class="scope-chip ${scope === "domain" ? "active" : ""}" data-action="set-scope" data-item-id="${esc(item.id)}" data-scope="domain">${esc(t(isZh, "Host only", "仅此地址"))}</button>
                 <button class="scope-chip ${scope === "app" ? "active" : ""}" data-action="set-scope" data-item-id="${esc(item.id)}" data-scope="app">${esc(t(isZh, "Whole app", "整个软件"))}</button>
                 <span class="spacer"></span>
                 ${
                   scope === "domain" && item.domains.length > 1
                     ? `<select class="mini-select mono" data-action="pick-reroute-host" data-item-id="${esc(item.id)}">
                          ${item.domains
                            .slice(0, 12)
                            .map(
                              (d) =>
                                `<option value="${esc(d.host)}" ${d.host === selectedHost ? "selected" : ""}>${esc(d.host)}</option>`
                            )
                            .join("")}
                        </select>`
                     : `<span class="mono truncate tone-muted">${esc(scope === "domain" ? selectedHost : baseApp)}</span>`
                 }
               </div>
               <div class="reroute-lanes-row">
                 ${
                   snap.settings.enableDedicatedLane
                     ? `<button class="lane-pick-btn ${item.lane === "dedicated" ? "active-dedicated" : ""}" data-action="apply-reroute" data-item-id="${esc(item.id)}" data-lane="dedicated" ${snap.isApplyingRuleChange || snap.mountStatus !== "ready" ? "disabled" : ""}>${iconSvg("shield", 10, "tone-dedicated")}<span>${esc(laneDisplayName(snap, "dedicated", isZh))}</span></button>`
                     : ""
                 }
                 <button class="lane-pick-btn ${item.lane === "proxy" ? "active-proxy" : ""}" data-action="apply-reroute" data-item-id="${esc(item.id)}" data-lane="proxy" ${snap.isApplyingRuleChange || snap.mountStatus !== "ready" ? "disabled" : ""}>${iconSvg("globe", 10, "tone-proxy")}<span>${esc(laneDisplayName(snap, "proxy", isZh))}</span></button>
                 <button class="lane-pick-btn ${item.lane === "direct" ? "active-direct" : ""}" data-action="apply-reroute" data-item-id="${esc(item.id)}" data-lane="direct" ${snap.isApplyingRuleChange || snap.mountStatus !== "ready" ? "disabled" : ""}>${iconSvg("bolt", 10, "tone-direct")}<span>${esc(t(isZh, "Direct", "直连"))}</span></button>
               </div>
               <div class="reroute-hint ${snap.mountStatus !== "ready" ? "tone-orange" : "tone-muted"}">${esc(
                 snap.mountStatus !== "ready"
                   ? t(isZh, "Click Enable above and reload Clash Verge once to activate instant hot-rerouting.", "请先在上方点击「启用一键热改分流」并在 Clash Verge 刷新配置，即可毫秒级生效。")
                   : t(isZh, "Writes top rule, hot-reloads Mihomo, closes old sockets. Undo anytime.", "写入置顶规则集、热重载核验并断开旧连接；随时可点「撤销」还原。")
               )}</div>
             </div>`
          : ""
      }
    </div>
  `;
}

function renderLiveTab(snap: HudSnapshot, ui: UiViewState, isZh: boolean): string {
  const filteredDedicated = filterItems(snap.dedicatedItems, ui.searchText);
  const filteredProxy = filterItems(snap.proxyItems, ui.searchText);
  const filteredDirect = filterItems(snap.directItems, ui.searchText);

  const dedName = laneDisplayName(snap, "dedicated", isZh);
  const proxyName = laneDisplayName(snap, "proxy", isZh);

  let dedSubtitle: string;
  if (snap.quotaGuardStatus.staticIpStatus && snap.settings.enableStaticIPExpiryAlert) {
    const st = snap.quotaGuardStatus.staticIpStatus;
    if (st.isExpired) {
      dedSubtitle = t(isZh, `Expired (${st.endDateShortText}) · Renew`, `已到期(${st.endDateShortText}) · 请续费`);
    } else if (st.isWarningSoon) {
      dedSubtitle = t(isZh, `${st.daysRemaining}d left (${st.endDateShortText})`, `剩 ${st.daysRemaining} 天到期(${st.endDateShortText})`);
    } else {
      const udp = snap.settings.dedicatedBlockUDP ? t(isZh, " · No UDP", " · 禁 UDP") : "";
      dedSubtitle = t(isZh, `${st.daysRemaining}d left${udp}`, `剩 ${st.daysRemaining} 天(${st.endDateShortText}到期)${udp}`);
    }
  } else {
    dedSubtitle = snap.settings.dedicatedBlockUDP
      ? t(isZh, "Dedicated exit · No UDP", "专属固定出口 · 自动禁 UDP")
      : t(isZh, "Dedicated exit", "专属固定出口");
  }

  const renderSection = (
    lane: RouteLane,
    title: string,
    subtitle: string,
    items: LaneGroupItem[]
  ): string => {
    const showAll = Boolean(ui.searchText.trim()) || ui.laneFilter !== null || ui.expandedLanes.has(lane);
    const slice = showAll ? items : items.slice(0, 4);
    return `
      <section class="lane-section">
        <div class="lane-header">
          ${iconSvg(laneIcon(lane), 12, `tone-${lane}`)}
          ${
            lane === "proxy"
              ? `<button class="node-trigger-pill ${ui.isNodePickerExpanded ? "active" : ""}" data-action="toggle-node-picker" title="${esc(t(isZh, "Switch proxy nodes and benchmark latency", "点击切换代理节点与并发测速"))}">
                   <span class="truncate">${esc(title)}</span>
                   ${
                     snap.currentActiveNodeDelayMs && snap.currentActiveNodeDelayMs > 0
                       ? `<span class="mono tabular tone-${delayTone(snap.currentActiveNodeDelayMs)}">${snap.currentActiveNodeDelayMs}ms</span>`
                       : ""
                   }
                   ${iconSvg(ui.isNodePickerExpanded ? "chevronUp" : "chevronDown", 11, "tone-proxy")}
                 </button>`
              : `<span class="lane-title truncate">${esc(title)}</span>`
          }
          <span class="count-pill tabular">${items.length}</span>
          <span class="spacer"></span>
          <span class="lane-subtitle truncate">${esc(subtitle)}</span>
        </div>
        ${lane === "proxy" && ui.isNodePickerExpanded ? renderNodePickerCard(snap, ui, isZh) : ""}
        ${
          items.length === 0
            ? `<div class="empty-hint">${esc(
                ui.searchText.trim()
                  ? t(isZh, "No matching connections", "无匹配记录")
                  : t(isZh, "No traffic in the last 10 minutes", "最近 10 分钟暂无流量经过此泳道")
              )}</div>`
            : `<div class="lane-list">
                 ${slice.map((it) => renderConnectionRow(snap, ui, it, isZh)).join("")}
                 ${
                   items.length > 4 && !ui.searchText.trim() && ui.laneFilter === null
                     ? `<button class="expand-more-btn" data-action="toggle-expand-lane" data-lane="${lane}">
                          ${iconSvg(ui.expandedLanes.has(lane) ? "chevronUp" : "chevronDown", 10)}
                          <span>${esc(
                            ui.expandedLanes.has(lane)
                              ? t(isZh, "Show fewer", "收起次要项")
                              : t(isZh, `Show ${items.length - 4} more`, `展开其余 ${items.length - 4} 项`)
                          )}</span>
                        </button>`
                     : ""
                 }
               </div>`
        }
      </section>
    `;
  };

  const hasExactLiveHost = (() => {
    const qHost = extractQueryableHost(ui.searchText);
    if (!qHost) return true;
    const all = [...filteredDedicated, ...filteredProxy, ...filteredDirect];
    if (all.length === 0) return false;
    return all.some(
      (i) =>
        i.primaryDomain.toLowerCase() === qHost ||
        i.domains.some((d) => d.host.toLowerCase() === qHost)
    );
  })();

  const showBypassBox =
    (ui.laneFilter === null || ui.laneFilter === "direct") &&
    (snap.bypassSummary.tunExcludedCidrs.length > 0 ||
      snap.bypassSummary.systemBypassDomains.length > 0);

  return `
    <div class="lane-filter-bar">
      <button class="filter-chip ${ui.laneFilter === null ? "active" : ""}" data-action="set-lane-filter" data-lane="">${esc(t(isZh, "All", "全部"))}</button>
      ${
        snap.settings.enableDedicatedLane
          ? `<button class="filter-chip ${ui.laneFilter === "dedicated" ? "active" : ""}" data-action="set-lane-filter" data-lane="dedicated">${iconSvg("shield", 10, "tone-dedicated")}<span>${esc(dedName)}</span><span class="chip-count tabular">${snap.dedicatedItems.length}</span></button>`
          : ""
      }
      <button class="filter-chip ${ui.laneFilter === "proxy" ? "active" : ""}" data-action="set-lane-filter" data-lane="proxy">${iconSvg("globe", 10, "tone-proxy")}<span>${esc(proxyName)}</span><span class="chip-count tabular">${snap.proxyItems.length}</span></button>
      <button class="filter-chip ${ui.laneFilter === "direct" ? "active" : ""}" data-action="set-lane-filter" data-lane="direct">${iconSvg("bolt", 10, "tone-direct")}<span>${esc(t(isZh, "Direct", "直连"))}</span><span class="chip-count tabular">${snap.directItems.length}</span></button>
    </div>
    <div class="drawer-scroll">
      ${!hasExactLiveHost && ui.simulation ? renderRouteSimulationCard(snap, ui.simulation, isZh) : ""}
      ${
        snap.settings.enableDedicatedLane && (ui.laneFilter === null || ui.laneFilter === "dedicated")
          ? renderSection("dedicated", dedName, dedSubtitle, filteredDedicated)
          : ""
      }
      ${
        ui.laneFilter === null || ui.laneFilter === "proxy"
          ? renderSection(
              "proxy",
              `${proxyName} · ${snap.quota.activeNode}`,
              snap.innerFilteredCount > 0
                ? t(isZh, `${snap.innerFilteredCount} relays`, `已隐去 ${snap.innerFilteredCount} 条中转`)
                : t(isZh, "Tap to switch", "点击节点可快切/测速"),
              filteredProxy
            )
          : ""
      }
      ${
        ui.laneFilter === null || ui.laneFilter === "direct"
          ? renderSection(
              "direct",
              t(isZh, "Direct", "直连"),
              t(isZh, "Direct + bypass", "低延迟直连 + 绕过规则"),
              filteredDirect
            )
          : ""
      }
      ${
        showBypassBox
          ? `<div class="bypass-box">
               <div class="bypass-head">${iconSvg("bypass", 12, "tone-direct")}<span>${esc(t(isZh, "Bypassing Clash (Always Direct)", "已走专用通道绕开 Clash（始终直连）"))}</span></div>
               ${
                 snap.bypassSummary.tunExcludedCidrs.length > 0
                   ? `<div class="bypass-line">${esc(t(isZh, `TUN exclude: ${snap.bypassSummary.tunExcludedCidrs.join(", ")}`, `TUN 路由排除：${snap.bypassSummary.tunExcludedCidrs.join("、")}`))}</div>`
                   : ""
               }
               ${
                 snap.bypassSummary.systemBypassDomains.length > 0
                   ? `<div class="bypass-line">${esc(
                       t(
                         isZh,
                         `System bypass: ${snap.bypassSummary.systemBypassDomains.slice(0, 5).join(", ")} (${snap.bypassSummary.systemBypassDomains.length} total)`,
                         `系统绕过白名单：${snap.bypassSummary.systemBypassDomains.slice(0, 5).join(", ")} 等 ${snap.bypassSummary.systemBypassDomains.length} 项`
                       )
                     )}</div>`
                   : ""
               }
             </div>`
          : ""
      }
    </div>
  `;
}

function renderScriptManagementCard(snap: HudSnapshot, ui: UiViewState, isZh: boolean): string {
  const dotCls =
    snap.mountStatus === "ready"
      ? "dot-green"
      : snap.mountStatus === "mountedPendingReload"
        ? "dot-orange"
        : "dot-muted";
  const statusTitle =
    snap.mountStatus === "ready"
      ? t(isZh, "Hot-Reroute Ready", "一键热改分流已就绪")
      : snap.mountStatus === "mountedPendingReload"
        ? t(isZh, "Mounted — Reload Profile in Clash Verge", "脚本已挂载，等待 Clash Verge 刷新")
        : t(isZh, "Hot-Reroute Not Enabled", "一键改分流尚未启用");

  return `
    <div class="settings-card">
      <div class="script-head">
        <span class="status-dot ${dotCls}"></span>
        <div class="banner-copy">
          <div class="banner-title">${esc(statusTitle)}</div>
          <div class="banner-sub">${esc(
            snap.loopbackListening
              ? t(isZh, "Local rule loopback 127.0.0.1:17899 active", "本机规则回环 127.0.0.1:17899 运行正常")
              : snap.loopbackError ?? t(isZh, "Starting local rule server…", "正在启动本机规则服务…")
          )}</div>
        </div>
        ${
          snap.mountStatus === "notMounted"
            ? !ui.confirmingRulesMount
              ? `<button class="surface-btn" data-action="ask-rules-mount" ${snap.isApplyingRuleChange ? "disabled" : ""}>${esc(t(isZh, "Enable", "启用改分流"))}</button>`
              : ""
            : !ui.confirmingRestore
              ? `<div class="btn-row">
                   ${
                     snap.isMountedScriptOutdated
                       ? `<button class="solid-btn btn-orange" data-action="confirm-mount" ${snap.isApplyingRuleChange ? "disabled" : ""}>${esc(t(isZh, "Update Script", "更新脚本"))}</button>`
                       : ""
                   }
                   <button class="ghost-btn" data-action="ask-restore" ${snap.isApplyingRuleChange ? "disabled" : ""}>${esc(t(isZh, "Restore", "还原原脚本"))}</button>
                 </div>`
              : ""
        }
      </div>
      ${
        ui.confirmingRulesMount && snap.mountStatus === "notMounted"
          ? `<div class="confirm-strip">
               <span>${esc(t(isZh, "Backs up script and validates JS:", "先备份原脚本并做语法校验后写入："))}</span>
               <span class="spacer"></span>
               <button class="ghost-btn" data-action="cancel-rules-mount">${esc(t(isZh, "Cancel", "取消"))}</button>
               <button class="solid-btn btn-blue" data-action="confirm-mount">${esc(t(isZh, "Confirm", "确认挂载"))}</button>
             </div>`
          : ""
      }
      ${
        ui.confirmingRestore
          ? `<div class="confirm-strip">
               <span>${esc(t(isZh, "Restore original Clash enhance script?", "确认还原 Clash 原始增强脚本？"))}</span>
               <span class="spacer"></span>
               <button class="ghost-btn" data-action="cancel-restore">${esc(t(isZh, "Cancel", "取消"))}</button>
               <button class="solid-btn btn-red" data-action="confirm-restore">${esc(t(isZh, "Restore", "确认还原"))}</button>
             </div>`
          : ""
      }
    </div>
  `;
}

function renderRulesTab(snap: HudSnapshot, ui: UiViewState, isZh: boolean): string {
  const q = ui.searchText.trim().toLowerCase();
  const managed = snap.managedOverrides.filter(
    (r) =>
      !q ||
      r.displayLabel.toLowerCase().includes(q) ||
      r.value.toLowerCase().includes(q) ||
      laneDisplayName(snap, r.lane, isZh).toLowerCase().includes(q)
  );
  const base = snap.clashBaseRules.filter(
    (r) =>
      !q ||
      r.pattern.toLowerCase().includes(q) ||
      r.source.toLowerCase().includes(q) ||
      laneDisplayName(snap, r.lane, isZh).toLowerCase().includes(q)
  );

  return `
    <div class="drawer-scroll">
      ${managed.length === 0 && base.length === 0 && ui.simulation ? renderRouteSimulationCard(snap, ui.simulation, isZh) : ""}
      ${renderScriptManagementCard(snap, ui, isZh)}
      <div class="section-heading">
        <span>${esc(t(isZh, "HUD Top-Priority Overrides", "本工具置顶规则（优先于所有订阅规则）"))}</span>
        <span class="count-pill tabular">${managed.length}</span>
      </div>
      ${
        managed.length === 0
          ? `<div class="empty-card">${esc(
              q
                ? t(isZh, "No matching override rules", "无匹配的置顶规则")
                : t(isZh, "No HUD override rules yet. Click Route on any connection in Live tab.", "还没有置顶规则。在「实时」点任意项的「改分流」即可添加。")
            )}</div>`
          : managed
              .map(
                (r) => `
              <div class="rule-row border-${r.lane}-soft">
                ${iconSvg(laneIcon(r.lane), 12, `tone-${r.lane}`)}
                <div class="rule-copy">
                  <div class="rule-label mono truncate">${esc(r.displayLabel)}</div>
                  <div class="rule-sub mono truncate tone-muted">${esc(matchTypeBadge(r.matchType, isZh))} · ${esc(formatRuleLine(r))}</div>
                </div>
                <span class="lane-badge badge-${r.lane}">${esc(laneDisplayName(snap, r.lane, isZh))}</span>
                <button class="icon-mini-btn danger" data-action="delete-rule" data-rule-id="${esc(r.id)}" ${snap.isApplyingRuleChange ? "disabled" : ""} title="${esc(t(isZh, "Delete rule and hot-reload", "删除此规则并热重载"))}">${iconSvg("trash", 12)}</button>
              </div>`
              )
              .join("")
      }
      <div class="section-heading">
        <span>${esc(t(isZh, "Existing Clash Verge Rules (Read-Only)", "Clash Verge 原有配置规则（只读展示）"))}</span>
        <span class="count-pill tabular">${base.length}</span>
      </div>
      ${base
        .map(
          (r) => `
          <div class="rule-row">
            ${iconSvg(laneIcon(r.lane), 12, `tone-${r.lane}`)}
            <div class="rule-copy">
              <div class="rule-label mono truncate">${esc(r.pattern)}</div>
              <div class="rule-sub truncate tone-muted">${esc(r.source)}</div>
            </div>
            <span class="lane-badge badge-${r.lane}">${esc(laneDisplayName(snap, r.lane, isZh))}</span>
          </div>`
        )
        .join("")}
    </div>
  `;
}

function renderToggle(key: string, checked: boolean): string {
  return `<button class="switch ${checked ? "on" : ""}" role="switch" aria-checked="${checked}" data-action="toggle-setting" data-key="${key}"><span class="switch-thumb"></span></button>`;
}

function renderStepper(label: string, valueText: string, key: string, step: number): string {
  return `
    <div class="stepper-row">
      <span class="tone-muted">${esc(label)}</span>
      <span class="spacer"></span>
      <button class="stepper-btn" data-action="step-setting" data-key="${key}" data-delta="${-step}">−</button>
      <span class="stepper-val mono tabular">${esc(valueText)}</span>
      <button class="stepper-btn" data-action="step-setting" data-key="${key}" data-delta="${step}">+</button>
    </div>
  `;
}

function renderSettingsTab(snap: HudSnapshot, ui: UiViewState, isZh: boolean): string {
  const s = snap.settings;
  const def = defaultHudSettings();
  const hasCustomThresholds =
    s.enableQuotaAlert !== def.enableQuotaAlert ||
    s.lowQuotaPercentThreshold !== def.lowQuotaPercentThreshold ||
    s.lowQuotaGBThreshold !== def.lowQuotaGBThreshold ||
    s.expiryWarningDays !== def.expiryWarningDays ||
    s.enableSpikeAlert !== def.enableSpikeAlert ||
    s.spikeThresholdMB !== def.spikeThresholdMB;

  const hasCustomKeywords =
    s.highRiskKeywords.length !== DEFAULT_HIGH_RISK_KEYWORDS.length ||
    s.highRiskKeywords.some((k, i) => k !== DEFAULT_HIGH_RISK_KEYWORDS[i]);

  const dedLabelVal = ui.draftDedicatedLabel ?? s.dedicatedLaneLabel;
  const expectedIpVal = ui.draftExpectedExitIP ?? s.expectedDedicatedExitIP;
  const probeProxyVal = ui.draftExitProbeProxy ?? s.dedicatedExitProbeProxy;
  const staticStartVal = ui.draftStaticIPStart ?? s.staticIPCycleStartISO;
  const customSocketVal = ui.draftCustomSocket ?? s.customSocketPath;

  const staticHealthSummary = !s.enableStaticIPHealthCheck
    ? t(isZh, "Background probe disabled", "已关闭后台连通体检")
    : snap.isStaticIpUnhealthy
      ? t(isZh, "Unreachable (2 consecutive timeouts)", "当前不可达（连续 2 次超时）")
      : snap.staticIpLatencyMs && snap.staticIpLatencyMs > 0
        ? t(isZh, `Every 3m · Last latency ${snap.staticIpLatencyMs} ms`, `每 3 分钟静默体检 · 最近连通 ${snap.staticIpLatencyMs} ms`)
        : t(isZh, "Checks every 3m; alerts after 2 timeouts", "每 3 分钟低频轻测，连续 2 次超时才提醒");

  const exitIpSummary = !s.enableExitIPDriftCheck
    ? t(isZh, "Verifies real public exit IP through dedicated proxy", "定时通过专属代理核对真实出口 IP 是否漂移")
    : snap.isExitIpDrifted
      ? t(
          isZh,
          `DRIFTED: got ${snap.detectedDedicatedExitIp ?? "?"} (expected ${s.expectedDedicatedExitIP})`,
          `出口漂移：实测 ${snap.detectedDedicatedExitIp ?? "?"}（期望 ${s.expectedDedicatedExitIP}）`
        )
      : snap.exitIpProbeError
        ? snap.exitIpProbeError
        : snap.detectedDedicatedExitIp
          ? t(isZh, `Every 10m · Verified ${snap.detectedDedicatedExitIp}`, `每 10 分钟核对 · 当前出口 ${snap.detectedDedicatedExitIp} 一致`)
          : t(isZh, "Checks every 10m via dedicated proxy", "每 10 分钟通过专属代理核对一次真实出口 IP");

  return `
    <div class="drawer-scroll settings-stack">
      <div class="settings-card">
        <div class="setting-row">
          <span class="setting-label bold">${esc(t(isZh, "Language / 语言", "界面语言 / Language"))}</span>
          <div class="segmented sm">
            <button class="seg-btn ${s.appLanguage === "system" ? "active" : ""}" data-action="set-lang" data-lang="system">${esc(t(isZh, "System", "跟随系统"))}</button>
            <button class="seg-btn ${s.appLanguage === "en" ? "active" : ""}" data-action="set-lang" data-lang="en">English</button>
            <button class="seg-btn ${s.appLanguage === "zh-Hans" ? "active" : ""}" data-action="set-lang" data-lang="zh-Hans">简体中文</button>
          </div>
        </div>
        <div class="divider"></div>
        <div class="setting-row">
          <div class="setting-copy">
            <div class="setting-label">${esc(t(isZh, "Launch at Login", "开机自动启动"))}</div>
            <div class="setting-desc">${esc(
              snap.autostartEnabled
                ? t(isZh, "Enabled via HKCU (no admin required)", "已开启（当前用户免管理员自启）")
                : t(isZh, "Off (HKCU per-user autostart)", "未开启（免管理员当前用户自启）")
            )}</div>
          </div>
          <button class="switch ${snap.autostartEnabled ? "on" : ""}" role="switch" aria-checked="${snap.autostartEnabled}" data-action="toggle-autostart"><span class="switch-thumb"></span></button>
        </div>
        <div class="divider"></div>
        <div class="setting-row">
          <div class="setting-copy">
            <div class="setting-label">${esc(t(isZh, "Auto-Hide Pill in Full Screen", "全屏应用时自动隐藏胶囊"))}</div>
            <div class="setting-desc">${esc(t(isZh, "Hides during video/games (reappears on critical red alerts)", "看全屏视频或游戏时自动隐身（遇高危红警仍现身）"))}</div>
          </div>
          ${renderToggle("hidePillInFullScreen", s.hidePillInFullScreen)}
        </div>
        <div class="divider"></div>
        <div class="setting-row">
          <div class="setting-copy">
            <div class="setting-label">${esc(t(isZh, "Quiet Edge-Peeking Mode", "平时半藏贴边模式"))}</div>
            <div class="setting-desc">${esc(t(isZh, "Tucks pill halfway into screen edge when idle", "无告警时半缩入屏幕边缘降低存在感，鼠标划过弹出"))}</div>
          </div>
          ${renderToggle("quietEdgePeekingMode", s.quietEdgePeekingMode)}
        </div>
        ${
          snap.availableSelectorGroups.length > 0
            ? `<div class="divider"></div>
               <div class="setting-row">
                 <span class="setting-label">${esc(t(isZh, "Main Proxy Group", "主代理策略组"))}</span>
                 <select class="mini-select" data-action="select-main-group">
                   <option value="" ${!s.mainSelectorGroupOverride ? "selected" : ""}>${esc(t(isZh, `Auto (${snap.mainSelectorGroupName})`, `自动 (${snap.mainSelectorGroupName})`))}</option>
                   ${snap.availableSelectorGroups
                     .map(
                       (g) =>
                         `<option value="${esc(g)}" ${s.mainSelectorGroupOverride === g ? "selected" : ""}>${esc(g)}</option>`
                     )
                     .join("")}
                 </select>
               </div>`
            : ""
        }
      </div>

      <div class="settings-card">
        <div class="setting-row">
          <span class="setting-label bold">${esc(t(isZh, "Quota & Traffic Spike Guards", "流量与偷跑守卫"))}</span>
          ${
            hasCustomThresholds
              ? `<button class="ghost-btn" data-action="reset-thresholds">${esc(t(isZh, "Reset", "恢复默认"))}</button>`
              : ""
          }
        </div>
        <div class="divider"></div>
        <div class="setting-row">
          <div class="setting-copy">
            <div class="setting-label">${esc(t(isZh, "Low Quota & Expiry Alerts", "流量低余量与快到期提醒"))}</div>
            <div class="setting-desc">${esc(t(isZh, "Amber badge & toast when quota or days drop below threshold", "百分比、GB 余量或到期天数触线时橙色预警"))}</div>
          </div>
          ${renderToggle("enableQuotaAlert", s.enableQuotaAlert)}
        </div>
        ${
          s.enableQuotaAlert
            ? `
              ${renderStepper(t(isZh, "Low quota %", "低余量比例线"), `< ${s.lowQuotaPercentThreshold}%`, "lowQuotaPercentThreshold", 5)}
              ${renderStepper(t(isZh, "Low quota GB", "低余量绝对值"), `< ${Math.round(s.lowQuotaGBThreshold)} GB`, "lowQuotaGBThreshold", 5)}
              ${renderStepper(t(isZh, "Expiry notice", "套餐到期提醒"), t(isZh, `< ${s.expiryWarningDays}d`, `< ${s.expiryWarningDays} 天`), "expiryWarningDays", 1)}
            `
            : ""
        }
        <div class="divider"></div>
        <div class="setting-row">
          <div class="setting-copy">
            <div class="setting-label">${esc(t(isZh, "5-Minute Proxy Traffic Spike Alert", "5 分钟代理流量暴增防偷跑"))}</div>
            <div class="setting-desc">${esc(t(isZh, "Flags any app burning proxy bandwidth rapidly", "单软件 5 分钟走代理增量超标时提醒并高亮"))}</div>
          </div>
          ${renderToggle("enableSpikeAlert", s.enableSpikeAlert)}
        </div>
        ${
          s.enableSpikeAlert
            ? renderStepper(t(isZh, "5-min threshold", "5 分钟暴增阈值"), `> ${s.spikeThresholdMB} MB`, "spikeThresholdMB", 100)
            : ""
        }
      </div>

      <div class="settings-card">
        <div class="setting-row">
          <div class="setting-copy">
            <div class="setting-label bold">${esc(t(isZh, "Dedicated / Static IP Lane (Optional)", "专属 / 静态 IP 出口（可选）"))}</div>
            <div class="setting-desc">${esc(t(isZh, "Adds a 3rd lane with AI leak guard, health checks & cycle alerts", "开启后新增第三泳道，支持高危 AI 走偏守卫与断连体检"))}</div>
          </div>
          ${renderToggle("enableDedicatedLane", s.enableDedicatedLane)}
        </div>
        ${
          s.enableDedicatedLane
            ? `
              <div class="divider"></div>
              <div class="setting-row">
                <span class="setting-label tone-muted">${esc(t(isZh, "Dedicated Proxy", "专属代理节点"))}</span>
                <select class="mini-select mono" data-action="select-dedicated-proxy">
                  <option value="" ${s.dedicatedProxyNames.length === 0 ? "selected" : ""}>${esc(t(isZh, "Auto (custom proxies)", "自动读取自定义代理"))}</option>
                  ${snap.availableDedicatedProxyCandidates
                    .map(
                      (p) =>
                        `<option value="${esc(p)}" ${s.dedicatedProxyNames.includes(p) ? "selected" : ""}>${esc(p)}</option>`
                    )
                    .join("")}
                </select>
              </div>
              <div class="input-row">
                <span class="tone-muted">${esc(t(isZh, "Lane Label", "泳道显示名称"))}</span>
                <span class="spacer"></span>
                <input class="mini-input" data-draft="dedicatedLaneLabel" value="${esc(dedLabelVal)}" placeholder="${esc(t(isZh, "e.g. Static JP", "如：静态日本 IP"))}" />
                <button class="ghost-btn tone-proxy" data-action="save-draft" data-draft="dedicatedLaneLabel">${esc(t(isZh, "Save", "保存"))}</button>
              </div>
              <div class="divider"></div>
              <div class="setting-row">
                <div class="setting-copy">
                  <div class="setting-label">${esc(t(isZh, "AI Route Leak Guard", "高危 AI 走偏红盾守卫"))}</div>
                  <div class="setting-desc">${esc(t(isZh, "Detects guarded AI apps/domains bypassing dedicated lane", "高危 AI 目标误走共享节点或直连时主动拦截提醒"))}</div>
                </div>
                ${renderToggle("enableHighRiskGuard", s.enableHighRiskGuard)}
              </div>
              ${
                s.enableHighRiskGuard
                  ? `
                    <div class="setting-row sub-indent">
                      <div class="setting-copy">
                        <div class="setting-label">${esc(t(isZh, "Silent Auto-Pullback to Dedicated", "走偏时先自动拉回专属出口"))}</div>
                        <div class="setting-desc">${esc(t(isZh, "Self-heals via top rule + closes old sockets", "静默写规则拉回并断旧连，拉不回再预警"))}</div>
                      </div>
                      ${renderToggle("autoPullbackHighRiskLeaks", s.autoPullbackHighRiskLeaks)}
                    </div>
                    <div class="setting-row sub-indent">
                      <div class="setting-copy">
                        <div class="setting-label">${esc(t(isZh, "Fail-Closed Strict Disconnect", "拉不回时强硬断连止血"))}</div>
                        <div class="setting-desc">${esc(t(isZh, "Continuously drops unresolved leaking sockets", "未挂载或拉回失败时持续掐断走偏连接"))}</div>
                      </div>
                      ${renderToggle("strictKillUnresolvedLeaks", s.strictKillUnresolvedLeaks)}
                    </div>
                  `
                  : ""
              }
              <div class="divider"></div>
              <div class="setting-row">
                <div class="setting-copy">
                  <div class="setting-label">${esc(t(isZh, "Silent Reachability Health Check", "断连静默体检"))}</div>
                  <div class="setting-desc ${snap.isStaticIpUnhealthy ? "tone-red" : ""}">${esc(staticHealthSummary)}</div>
                </div>
                <button class="ghost-btn" data-action="recheck-static-health" ${snap.isProbingStaticIpHealth ? "disabled" : ""}>${esc(snap.isProbingStaticIpHealth ? "…" : t(isZh, "Check", "立即检测"))}</button>
                ${renderToggle("enableStaticIPHealthCheck", s.enableStaticIPHealthCheck)}
              </div>
              <div class="divider"></div>
              <div class="setting-row">
                <div class="setting-copy">
                  <div class="setting-label">${esc(t(isZh, "Exit IP Drift Detection", "真实出口 IP 漂移检测"))}</div>
                  <div class="setting-desc ${snap.isExitIpDrifted ? "tone-red" : ""}">${esc(exitIpSummary)}</div>
                </div>
                <button class="ghost-btn" data-action="recheck-exit-ip" ${snap.isProbingExitIp || !s.expectedDedicatedExitIP ? "disabled" : ""}>${esc(snap.isProbingExitIp ? "…" : t(isZh, "Verify", "立即核验"))}</button>
                ${renderToggle("enableExitIPDriftCheck", s.enableExitIPDriftCheck)}
              </div>
              ${
                s.enableExitIPDriftCheck
                  ? `
                    <div class="input-row">
                      <span class="tone-muted">${esc(t(isZh, "Expected IP", "期望出口 IP"))}</span>
                      <span class="spacer"></span>
                      <input class="mini-input mono" data-draft="expectedDedicatedExitIP" value="${esc(expectedIpVal)}" placeholder="203.0.113.10" />
                      <button class="ghost-btn tone-proxy" data-action="save-draft" data-draft="expectedDedicatedExitIP">${esc(t(isZh, "Save", "保存"))}</button>
                    </div>
                    <div class="input-row">
                      <span class="tone-muted">${esc(t(isZh, "Probe Proxy", "检测代理"))}</span>
                      <span class="spacer"></span>
                      <input class="mini-input mono wide" data-draft="dedicatedExitProbeProxy" value="${esc(probeProxyVal)}" placeholder="${esc(snap.autoDetectedExitProbeProxy ?? "http://127.0.0.1:17897")}" />
                      <button class="ghost-btn tone-proxy" data-action="save-draft" data-draft="dedicatedExitProbeProxy">${esc(t(isZh, "Save", "保存"))}</button>
                    </div>
                  `
                  : ""
              }
              <div class="divider"></div>
              <div class="setting-row">
                <div class="setting-copy">
                  <div class="setting-label">${esc(t(isZh, "Renewal Cycle Reminder", "专属 IP 续费周期提醒"))}</div>
                  <div class="setting-desc">${esc(
                    snap.quotaGuardStatus.staticIpStatus
                      ? t(
                          isZh,
                          `Due ${snap.quotaGuardStatus.staticIpStatus.cycleEndIso} (${snap.quotaGuardStatus.staticIpStatus.daysRemaining <= 0 ? "expired" : `${snap.quotaGuardStatus.staticIpStatus.daysRemaining}d left`})`,
                          `当前到期 ${snap.quotaGuardStatus.staticIpStatus.cycleEndIso}（${snap.quotaGuardStatus.staticIpStatus.daysRemaining <= 0 ? "已到期" : `还剩 ${snap.quotaGuardStatus.staticIpStatus.daysRemaining} 天`}）`
                        )
                      : t(isZh, "Set start date to track recurring renewal", "填写起始购买日即可按周期提前预警")
                  )}</div>
                </div>
                ${renderToggle("enableStaticIPExpiryAlert", s.enableStaticIPExpiryAlert)}
              </div>
              ${
                s.enableStaticIPExpiryAlert
                  ? `
                    <div class="input-row">
                      <span class="tone-muted">${esc(t(isZh, "Cycle start", "起始购买日"))}</span>
                      <span class="spacer"></span>
                      <input class="mini-input mono" data-draft="staticIPCycleStartISO" value="${esc(staticStartVal)}" placeholder="YYYY-MM-DD" />
                      <button class="ghost-btn tone-proxy" data-action="save-draft" data-draft="staticIPCycleStartISO">${esc(t(isZh, "Save", "保存"))}</button>
                    </div>
                    ${renderStepper(t(isZh, "Cycle length", "循环周期"), t(isZh, `${s.staticIPCycleDays}d`, `${s.staticIPCycleDays} 天`), "staticIPCycleDays", 1)}
                    ${renderStepper(t(isZh, "Warn before", "到期前提醒"), t(isZh, `${s.staticIPWarningDays}d prior`, `提前 ${s.staticIPWarningDays} 天`), "staticIPWarningDays", 1)}
                    <div class="setting-row">
                      <div class="setting-copy">
                        <div class="setting-label">${esc(t(isZh, "Auto-rollover if still reachable", "超期仍可用时自动滚入下周期"))}</div>
                      </div>
                      ${renderToggle("staticIPAutoRolloverIfAlive", s.staticIPAutoRolloverIfAlive)}
                    </div>
                    <div class="align-right">
                      <button class="ghost-btn tone-dedicated" data-action="renew-static-cycle">${esc(t(isZh, `Renewed +${s.staticIPCycleDays}d`, `手动已续费 +${s.staticIPCycleDays} 天`))}</button>
                    </div>
                  `
                  : ""
              }
            `
            : ""
        }
      </div>

      ${
        s.enableDedicatedLane
          ? `<div class="settings-card">
               <div class="setting-row">
                 <span class="setting-label bold">${esc(t(isZh, `AI Guard Watchlist (${s.highRiskKeywords.length})`, `高危 AI 守卫名单 (${s.highRiskKeywords.length})`))}</span>
                 ${
                   hasCustomKeywords
                     ? `<button class="ghost-btn" data-action="reset-keywords">${esc(t(isZh, "Reset", "恢复默认名单"))}</button>`
                     : ""
                 }
               </div>
               <div class="input-row">
                 <input class="mini-input mono flex-1" data-draft="newGuardKeyword" value="${esc(ui.newGuardKeyword)}" placeholder="${esc(t(isZh, "Add domain or app (e.g. claude.ai, ChatGPT.exe)", "新增域名或程序（如 claude.ai、ChatGPT.exe）"))}" />
                 <button class="surface-btn" data-action="add-keyword" ${!ui.newGuardKeyword.trim() ? "disabled" : ""}>${esc(t(isZh, "Add", "添加"))}</button>
               </div>
               <div class="keyword-grid">
                 ${s.highRiskKeywords
                   .map(
                     (kw) => `
                     <span class="keyword-chip mono">
                       <span class="truncate">${esc(kw)}</span>
                       <button class="icon-mini-btn" data-action="remove-keyword" data-kw="${esc(kw)}" aria-label="Remove">${iconSvg("xmark", 9)}</button>
                     </span>`
                   )
                   .join("")}
               </div>
             </div>`
          : ""
      }

      ${renderScriptManagementCard(snap, ui, isZh)}

      <div class="settings-card">
        <div class="setting-label tone-muted">${esc(t(isZh, "Mihomo Named Pipe / TCP (leave blank to auto-detect)", "Mihomo Named Pipe / TCP 路径（留空自动探测）"))}</div>
        <div class="input-row">
          <input class="mini-input mono flex-1" data-draft="customSocketPath" value="${esc(customSocketVal)}" placeholder="${esc(t(isZh, "Auto-detects clash-verge.yaml pipe & TCP", "自动探测 clash-verge.yaml 命名管道与端口"))}" />
          <button class="ghost-btn tone-proxy" data-action="save-draft" data-draft="customSocketPath">${esc(t(isZh, "Save", "保存"))}</button>
        </div>
      </div>
    </div>
  `;
}

export function renderFullDrawerHtml(snap: HudSnapshot, ui: UiViewState, isZh: boolean): string {
  let bodyHtml: string;
  if (!snap.isConnected && snap.lastPollError && ui.selectedTab !== 2) {
    bodyHtml = `
      <div class="disconnected-box">
        ${iconSvg("boltSlash", 28, "tone-muted")}
        <div class="disconnected-msg">${esc(snap.lastPollError)}</div>
        <button class="solid-btn btn-blue" data-action="launch-clash">${iconSvg("power", 12)}${esc(t(isZh, "Launch Clash Verge", "一键启动 Clash Verge"))}</button>
      </div>
    `;
  } else if (ui.selectedTab === 0) {
    bodyHtml = renderLiveTab(snap, ui, isZh);
  } else if (ui.selectedTab === 1) {
    bodyHtml = renderRulesTab(snap, ui, isZh);
  } else {
    bodyHtml = renderSettingsTab(snap, ui, isZh);
  }

  return `
    <div class="stage-drawer" data-stage="drawer">
      ${renderDrawerHeader(snap, ui, isZh)}
      ${renderAlertBanner(snap, isZh)}
      ${renderMountBanner(snap, ui, isZh)}
      ${renderToolbar(snap, ui, isZh)}
      <div class="drawer-body">${bodyHtml}</div>
      ${
        snap.feedbackToast
          ? `<div class="toast-bar ${snap.feedbackToast.isError ? "is-error" : "is-ok"}">
               ${iconSvg(snap.feedbackToast.isError ? "alertTriangle" : "checkCircle", 12, snap.feedbackToast.isError ? "tone-red" : "tone-direct")}
               <span class="toast-msg">${esc(snap.feedbackToast.message)}</span>
               <span class="spacer"></span>
               ${
                 snap.feedbackToast.showUndo && snap.canUndo
                   ? `<button class="link-btn" data-action="undo-rule">${esc(t(isZh, "Undo", "撤销上一步"))}</button>`
                   : ""
               }
               <button class="link-btn muted" data-action="dismiss-toast">${esc(t(isZh, "Dismiss", "关闭"))}</button>
             </div>`
          : ""
      }
      <footer class="drawer-footer">
        <span class="footer-status">
          <span class="status-dot sm ${snap.isConnected ? "dot-green" : "dot-muted"}"></span>
          <span>${esc(snap.isConnected ? t(isZh, "Live · Clash Verge", "实时直连 Clash Verge") : t(isZh, "Offline", "未连接"))}</span>
          ${
            snap.rejectedCount > 0
              ? `<span>${esc(t(isZh, `· Blocked ${snap.rejectedCount}`, `· 拦UDP/广告 ${snap.rejectedCount}`))}</span>`
              : ""
          }
        </span>
        <span class="spacer"></span>
        ${
          snap.canUndo
            ? `<button class="ghost-btn tone-proxy" data-action="undo-rule" ${snap.isApplyingRuleChange ? "disabled" : ""} title="${esc(snap.latestUndoDescription ?? "")}">${esc(t(isZh, "Undo", "撤销上一步"))}</button>`
            : ""
        }
        <button class="ghost-btn" data-action="quit-app">${esc(t(isZh, "Quit", "退出"))}</button>
      </footer>
    </div>
  `;
}

export function renderHudHtml(snap: HudSnapshot, ui: UiViewState, systemLocale?: string): string {
  const isZh = isChineseLanguage(snap.settings.appLanguage, systemLocale);
  if (snap.stage === "pill") return renderEdgePillHtml(snap, isZh);
  if (snap.stage === "peek") return renderPeekCardHtml(snap, isZh);
  return renderFullDrawerHtml(snap, ui, isZh);
}

export class HudAppController {
  private root: HTMLElement;
  private bridge: HudBridge;
  private snap!: HudSnapshot;
  private ui!: UiViewState;
  private hoverDwellTimer: number | null = null;
  private leaveCollapseTimer: number | null = null;
  private simQueryId = 0;

  constructor(root: HTMLElement, bridge: HudBridge) {
    this.root = root;
    this.bridge = bridge;
  }

  async mount(): Promise<void> {
    this.snap = await this.bridge.getSnapshot();
    this.ui = createInitialUiState(this.snap);
    this.syncDocumentTheme();
    await this.refreshSimulationIfNeeded();
    this.render();
    this.bindEvents();

    await this.bridge.subscribe((next) => {
      this.snap = next;
      if (!next.settings.enableDedicatedLane && this.ui.laneFilter === "dedicated") {
        this.ui.laneFilter = null;
      }
      this.syncDocumentTheme();
      this.render();
    });
  }

  private syncDocumentTheme(): void {
    const html = document.documentElement;
    const isZh = isChineseLanguage(this.snap.settings.appLanguage);
    html.lang = isZh ? "zh-Hans" : "en";
    const prefersDark =
      typeof window !== "undefined" &&
      window.matchMedia &&
      window.matchMedia("(prefers-color-scheme: dark)").matches;
    const theme = this.snap.demo.appearance ?? (prefersDark ? "dark" : "light");
    html.dataset.theme = theme;
    html.dataset.backdrop = this.snap.backdropMode;
    html.dataset.stage = this.snap.stage;
  }

  private render(): void {
    const activeEl = document.activeElement as HTMLInputElement | null;
    const activeId = activeEl?.id || "";
    const activeDraft = activeEl?.dataset?.draft || "";
    const selStart = activeEl?.selectionStart ?? null;
    const selEnd = activeEl?.selectionEnd ?? null;
    const prevScroll = this.root.querySelector<HTMLElement>(".drawer-scroll")?.scrollTop ?? 0;
    const prevNodeScroll =
      this.root.querySelector<HTMLElement>(".node-list-scroll")?.scrollTop ?? 0;

    this.root.innerHTML = renderHudHtml(this.snap, this.ui);

    const nextScroll = this.root.querySelector<HTMLElement>(".drawer-scroll");
    if (nextScroll) nextScroll.scrollTop = prevScroll;
    const nextNodeScroll = this.root.querySelector<HTMLElement>(".node-list-scroll");
    if (nextNodeScroll) nextNodeScroll.scrollTop = prevNodeScroll;

    if (activeId || activeDraft) {
      const target = activeId
        ? this.root.querySelector<HTMLInputElement>(`#${activeId}`)
        : this.root.querySelector<HTMLInputElement>(`input[data-draft="${activeDraft}"]`);
      if (target) {
        target.focus();
        if (selStart !== null && selEnd !== null) {
          target.setSelectionRange(selStart, selEnd);
        }
      }
    }
  }

  private async refreshSimulationIfNeeded(): Promise<void> {
    const q = this.ui.searchText.trim();
    if (!q || !extractQueryableHost(q)) {
      this.ui.simulation = null;
      return;
    }
    const myId = ++this.simQueryId;
    const sim = await this.bridge.simulateRoute(q);
    if (myId === this.simQueryId) {
      this.ui.simulation = sim;
    }
  }

  private clearTimers(): void {
    if (this.hoverDwellTimer !== null) {
      window.clearTimeout(this.hoverDwellTimer);
      this.hoverDwellTimer = null;
    }
    if (this.leaveCollapseTimer !== null) {
      window.clearTimeout(this.leaveCollapseTimer);
      this.leaveCollapseTimer = null;
    }
  }

  private findItemById(id: string): LaneGroupItem | null {
    return (
      this.snap.dedicatedItems.find((i) => i.id === id) ??
      this.snap.proxyItems.find((i) => i.id === id) ??
      this.snap.directItems.find((i) => i.id === id) ??
      null
    );
  }

  private async applySettingsPatch(mutator: (draft: HUDSettings) => void): Promise<void> {
    const next: HUDSettings = structuredClone(this.snap.settings);
    mutator(next);
    try {
      this.snap = await this.bridge.updateSettings(next);
      this.syncDocumentTheme();
      this.render();
    } catch (err) {
      this.snap.feedbackToast = {
        message: String(err),
        isError: true,
        showUndo: false
      };
      this.render();
    }
  }

  private bindEvents(): void {
    // Esc key collapses drawer/peek to edge pill
    window.addEventListener("keydown", (ev) => {
      if (ev.key === "Escape") {
        const active = document.activeElement as HTMLElement | null;
        if (active && (active.tagName === "INPUT" || active.tagName === "SELECT")) {
          active.blur();
          return;
        }
        if (this.snap.stage !== "pill") {
          void this.bridge.setDisplayStage("pill").then((s) => {
            this.snap = s;
            this.syncDocumentTheme();
            this.render();
          });
        }
      }
    });

    // Hover 100ms dwell on Pill -> Peek Card; mouseleave on Peek/Drawer -> auto-collapse if unpinned
    this.root.addEventListener("pointerenter", () => {
      this.clearTimers();
      if (this.snap.stage === "pill" && !this.snap.demo.pinned) {
        this.hoverDwellTimer = window.setTimeout(() => {
          if (this.snap.stage === "pill") {
            void this.bridge.setDisplayStage("peek").then((s) => {
              this.snap = s;
              this.syncDocumentTheme();
              this.render();
            });
          }
        }, 100);
      }
    });

    this.root.addEventListener("pointerleave", () => {
      this.clearTimers();
      if (this.snap.stage !== "pill" && !this.ui.isPinned && !this.snap.demo.enabled) {
        this.leaveCollapseTimer = window.setTimeout(() => {
          if (this.snap.stage !== "pill" && !this.ui.isPinned) {
            void this.bridge.setDisplayStage("pill").then((s) => {
              this.snap = s;
              this.syncDocumentTheme();
              this.render();
            });
          }
        }, 420);
      }
    });

    // Native window drag on drag handles or pill drag (>4px threshold so click still opens drawer)
    this.root.addEventListener("mousedown", (ev) => {
      if (ev.button !== 0 || !this.bridge.isTauri) return;
      const target = ev.target as HTMLElement | null;
      if (!target) return;
      if (target.closest("button, input, select, a")) return;
      if (target.closest("[data-drag-handle='1']")) {
        void this.bridge.startWindowDrag().then(() => {
          window.setTimeout(() => {
            void this.bridge.syncDockAnchorFromWindow();
          }, 120);
        });
        return;
      }
      if (target.closest(".stage-pill")) {
        const startX = ev.screenX;
        const startY = ev.screenY;
        const onMove = (moveEv: MouseEvent) => {
          if (Math.hypot(moveEv.screenX - startX, moveEv.screenY - startY) > 4) {
            cleanup();
            this.clearTimers();
            void this.bridge.startWindowDrag().then(() => {
              window.setTimeout(() => {
                void this.bridge.syncDockAnchorFromWindow();
              }, 120);
            });
          }
        };
        const cleanup = () => {
          window.removeEventListener("mousemove", onMove);
          window.removeEventListener("mouseup", cleanup);
        };
        window.addEventListener("mousemove", onMove);
        window.addEventListener("mouseup", cleanup);
      }
    });

    // Live input handlers
    this.root.addEventListener("input", (ev) => {
      const target = ev.target as HTMLInputElement | null;
      if (!target) return;
      if (target.id === "hud-search-input") {
        this.ui.searchText = target.value;
        if (this.ui.searchText.trim() && this.ui.selectedTab === 2) {
          this.ui.selectedTab = 0;
        }
        void this.refreshSimulationIfNeeded().then(() => this.render());
        return;
      }
      const draftKey = target.dataset.draft;
      if (!draftKey) return;
      if (draftKey === "newGuardKeyword") this.ui.newGuardKeyword = target.value;
      else if (draftKey === "dedicatedLaneLabel") this.ui.draftDedicatedLabel = target.value;
      else if (draftKey === "expectedDedicatedExitIP") this.ui.draftExpectedExitIP = target.value;
      else if (draftKey === "dedicatedExitProbeProxy") this.ui.draftExitProbeProxy = target.value;
      else if (draftKey === "staticIPCycleStartISO") this.ui.draftStaticIPStart = target.value;
      else if (draftKey === "customSocketPath") this.ui.draftCustomSocket = target.value;
    });

    this.root.addEventListener("change", (ev) => {
      const target = ev.target as HTMLSelectElement | null;
      if (!target) return;
      const action = target.dataset.action;
      if (action === "pick-reroute-host" && target.dataset.itemId) {
        this.ui.rerouteHostById[target.dataset.itemId] = target.value;
        this.render();
      } else if (action === "select-main-group") {
        void this.applySettingsPatch((d) => {
          d.mainSelectorGroupOverride = target.value;
        });
      } else if (action === "select-dedicated-proxy") {
        void this.applySettingsPatch((d) => {
          d.dedicatedProxyNames = target.value ? [target.value] : [];
        });
      }
    });

    // Delegated clicks
    this.root.addEventListener("click", (ev) => {
      const target = (ev.target as HTMLElement | null)?.closest<HTMLElement>("[data-action]");
      if (!target) return;
      const action = target.dataset.action;
      if (!action) return;
      ev.stopPropagation();
      void this.handleAction(action, target);
    });
  }

  private async handleAction(action: string, el: HTMLElement): Promise<void> {
    switch (action) {
      case "pill-click":
      case "expand-drawer":
        this.clearTimers();
        this.ui.laneFilter = null;
        this.snap = await this.bridge.setDisplayStage("drawer");
        this.syncDocumentTheme();
        this.render();
        return;

      case "expand-lane": {
        this.clearTimers();
        const lane = el.dataset.lane as RouteLane | undefined;
        this.ui.laneFilter = lane ?? null;
        this.ui.selectedTab = 0;
        this.snap = await this.bridge.setDisplayStage("drawer");
        this.syncDocumentTheme();
        this.render();
        return;
      }

      case "collapse-pill":
        this.clearTimers();
        this.snap = await this.bridge.setDisplayStage("pill");
        this.syncDocumentTheme();
        this.render();
        return;

      case "toggle-pin":
        this.ui.isPinned = !this.ui.isPinned;
        this.render();
        return;

      case "switch-tab": {
        const tab = Number(el.dataset.tab ?? "0") as 0 | 1 | 2;
        this.ui.selectedTab = tab;
        this.render();
        return;
      }

      case "clear-search":
        this.ui.searchText = "";
        this.ui.simulation = null;
        this.render();
        return;

      case "set-lane-filter": {
        const raw = el.dataset.lane || "";
        const next = raw ? (raw as RouteLane) : null;
        this.ui.laneFilter = this.ui.laneFilter === next ? null : next;
        this.render();
        return;
      }

      case "toggle-expand-lane": {
        const lane = el.dataset.lane as RouteLane | undefined;
        if (!lane) return;
        if (this.ui.expandedLanes.has(lane)) this.ui.expandedLanes.delete(lane);
        else this.ui.expandedLanes.add(lane);
        this.render();
        return;
      }

      case "toggle-detail": {
        const id = el.dataset.itemId;
        if (!id) return;
        if (this.ui.expandedDetailIds.has(id)) this.ui.expandedDetailIds.delete(id);
        else this.ui.expandedDetailIds.add(id);
        this.render();
        return;
      }

      case "toggle-reroute": {
        const id = el.dataset.itemId ?? null;
        this.ui.openRerouteId = this.ui.openRerouteId === id ? null : id;
        this.render();
        return;
      }

      case "set-scope": {
        const id = el.dataset.itemId;
        const scope = el.dataset.scope as RerouteScope | undefined;
        if (id && scope) {
          this.ui.rerouteScopeById[id] = scope;
          this.render();
        }
        return;
      }

      case "apply-reroute":
      case "quick-pullback": {
        const id = el.dataset.itemId;
        if (!id) return;
        const item = this.findItemById(id);
        if (!item) return;
        const lane =
          action === "quick-pullback"
            ? "dedicated"
            : ((el.dataset.lane as RouteLane | undefined) ?? "proxy");
        const scope = this.ui.rerouteScopeById[id] ?? "domain";
        const host = this.ui.rerouteHostById[id] ?? item.primaryDomain;
        this.ui.openRerouteId = null;
        this.snap = await this.bridge.applyReroute({
          scope,
          host,
          rawProcess: item.rawProcess,
          processPath: item.sampleProcessPath,
          appName: item.appName,
          targetLane: lane
        });
        await this.refreshSimulationIfNeeded();
        this.render();
        return;
      }

      case "preset-sim": {
        const host = el.dataset.host;
        const lane = el.dataset.lane as RouteLane | undefined;
        if (!host || !lane) return;
        this.snap = await this.bridge.applySimulatedDomainRule(host, lane);
        await this.refreshSimulationIfNeeded();
        this.render();
        return;
      }

      case "toggle-node-picker":
        this.ui.isNodePickerExpanded = !this.ui.isNodePickerExpanded;
        this.render();
        return;

      case "select-region": {
        const raw = el.dataset.region || "";
        const reg = raw ? (raw as ProxyRegion) : null;
        this.ui.selectedNodeRegion = this.ui.selectedNodeRegion === reg ? null : reg;
        this.render();
        return;
      }

      case "select-node": {
        const node = el.dataset.node;
        if (!node) return;
        this.snap = await this.bridge.selectProxyNode(node);
        await this.refreshSimulationIfNeeded();
        this.render();
        return;
      }

      case "ping-node": {
        const node = el.dataset.node;
        if (!node) return;
        this.snap = await this.bridge.testSingleNodeDelay(node);
        this.render();
        return;
      }

      case "ping-region":
        this.snap = await this.bridge.testRegionNodeDelays(this.ui.selectedNodeRegion);
        this.render();
        return;

      case "fastest-node":
        this.snap = await this.bridge.switchToFastestNode(this.ui.selectedNodeRegion);
        await this.refreshSimulationIfNeeded();
        this.render();
        return;

      case "delete-rule": {
        const id = el.dataset.ruleId;
        if (!id) return;
        this.snap = await this.bridge.deleteManagedOverride(id);
        await this.refreshSimulationIfNeeded();
        this.render();
        return;
      }

      case "undo-rule":
        this.snap = await this.bridge.undoLastRuleAction();
        await this.refreshSimulationIfNeeded();
        this.render();
        return;

      case "ask-mount":
        this.ui.confirmingMount = true;
        this.render();
        return;
      case "cancel-mount":
        this.ui.confirmingMount = false;
        this.render();
        return;
      case "ask-rules-mount":
        this.ui.confirmingRulesMount = true;
        this.render();
        return;
      case "cancel-rules-mount":
        this.ui.confirmingRulesMount = false;
        this.render();
        return;
      case "confirm-mount":
        this.ui.confirmingMount = false;
        this.ui.confirmingRulesMount = false;
        this.snap = await this.bridge.enableOneClickReroute();
        this.render();
        return;

      case "ask-restore":
        this.ui.confirmingRestore = true;
        this.render();
        return;
      case "cancel-restore":
        this.ui.confirmingRestore = false;
        this.render();
        return;
      case "confirm-restore":
        this.ui.confirmingRestore = false;
        this.snap = await this.bridge.restoreOriginalClashScript();
        this.render();
        return;

      case "refresh-mount":
        this.snap = await this.bridge.refreshMountStatus();
        this.render();
        return;

      case "refresh-quota":
        this.snap = await this.bridge.refreshQuotaNow();
        this.render();
        return;

      case "recheck-static-health":
        this.snap = await this.bridge.recheckStaticIpHealth();
        this.render();
        return;

      case "recheck-exit-ip":
        this.snap = await this.bridge.recheckExitIp();
        this.render();
        return;

      case "renew-static-cycle":
        this.snap = await this.bridge.renewStaticIpCycle();
        this.ui.draftStaticIPStart = null;
        this.render();
        return;

      case "locate-spike":
        this.ui.selectedTab = 0;
        this.ui.laneFilter = null;
        this.ui.searchText = el.dataset.app ?? "";
        this.render();
        return;

      case "dismiss-toast":
        this.snap = await this.bridge.dismissToast();
        this.render();
        return;

      case "dismiss-auto-heal":
        this.snap = await this.bridge.dismissRecentAutoHeal();
        this.render();
        return;

      case "set-lang": {
        const lang = el.dataset.lang as AppLanguage | undefined;
        if (!lang) return;
        await this.applySettingsPatch((d) => {
          d.appLanguage = lang;
        });
        return;
      }

      case "toggle-autostart":
        this.snap = await this.bridge.setAutostartEnabled(!this.snap.autostartEnabled);
        this.render();
        return;

      case "toggle-setting": {
        const key = el.dataset.key as keyof HUDSettings | undefined;
        if (!key) return;
        await this.applySettingsPatch((d) => {
          const cur = d[key];
          if (typeof cur === "boolean") {
            (d as unknown as Record<string, boolean>)[key] = !cur;
          }
        });
        return;
      }

      case "step-setting": {
        const key = el.dataset.key as keyof HUDSettings | undefined;
        const delta = Number(el.dataset.delta ?? "0");
        if (!key || !delta) return;
        await this.applySettingsPatch((d) => {
          if (key === "lowQuotaPercentThreshold") {
            d.lowQuotaPercentThreshold = Math.min(50, Math.max(5, d.lowQuotaPercentThreshold + delta));
          } else if (key === "lowQuotaGBThreshold") {
            d.lowQuotaGBThreshold = Math.min(200, Math.max(5, d.lowQuotaGBThreshold + delta));
          } else if (key === "expiryWarningDays") {
            d.expiryWarningDays = Math.min(30, Math.max(1, d.expiryWarningDays + delta));
          } else if (key === "spikeThresholdMB") {
            d.spikeThresholdMB = Math.min(3000, Math.max(100, d.spikeThresholdMB + delta));
          } else if (key === "staticIPCycleDays") {
            d.staticIPCycleDays = Math.min(365, Math.max(7, d.staticIPCycleDays + delta));
          } else if (key === "staticIPWarningDays") {
            d.staticIPWarningDays = Math.min(15, Math.max(1, d.staticIPWarningDays + delta));
          }
        });
        return;
      }

      case "reset-thresholds": {
        const def = defaultHudSettings();
        await this.applySettingsPatch((d) => {
          d.enableQuotaAlert = def.enableQuotaAlert;
          d.lowQuotaPercentThreshold = def.lowQuotaPercentThreshold;
          d.lowQuotaGBThreshold = def.lowQuotaGBThreshold;
          d.expiryWarningDays = def.expiryWarningDays;
          d.enableSpikeAlert = def.enableSpikeAlert;
          d.spikeThresholdMB = def.spikeThresholdMB;
        });
        return;
      }

      case "save-draft": {
        const draftKey = el.dataset.draft;
        if (!draftKey) return;
        await this.applySettingsPatch((d) => {
          if (draftKey === "dedicatedLaneLabel" && this.ui.draftDedicatedLabel !== null) {
            d.dedicatedLaneLabel = this.ui.draftDedicatedLabel.trim();
            this.ui.draftDedicatedLabel = null;
          } else if (draftKey === "expectedDedicatedExitIP" && this.ui.draftExpectedExitIP !== null) {
            d.expectedDedicatedExitIP = this.ui.draftExpectedExitIP.trim();
            this.ui.draftExpectedExitIP = null;
          } else if (draftKey === "dedicatedExitProbeProxy" && this.ui.draftExitProbeProxy !== null) {
            d.dedicatedExitProbeProxy = this.ui.draftExitProbeProxy.trim();
            this.ui.draftExitProbeProxy = null;
          } else if (draftKey === "staticIPCycleStartISO" && this.ui.draftStaticIPStart !== null) {
            d.staticIPCycleStartISO = this.ui.draftStaticIPStart.trim();
            this.ui.draftStaticIPStart = null;
          } else if (draftKey === "customSocketPath" && this.ui.draftCustomSocket !== null) {
            d.customSocketPath = this.ui.draftCustomSocket.trim();
            this.ui.draftCustomSocket = null;
          }
        });
        return;
      }

      case "add-keyword": {
        const kw = this.ui.newGuardKeyword.trim();
        if (!kw) return;
        this.ui.newGuardKeyword = "";
        await this.applySettingsPatch((d) => {
          if (!d.highRiskKeywords.includes(kw.toLowerCase())) {
            d.highRiskKeywords = [...d.highRiskKeywords, kw];
          }
        });
        return;
      }

      case "remove-keyword": {
        const kw = el.dataset.kw;
        if (!kw) return;
        await this.applySettingsPatch((d) => {
          d.highRiskKeywords = d.highRiskKeywords.filter((k) => k !== kw);
        });
        return;
      }

      case "reset-keywords":
        await this.applySettingsPatch((d) => {
          d.highRiskKeywords = [...DEFAULT_HIGH_RISK_KEYWORDS];
        });
        return;

      case "launch-clash":
        await this.bridge.launchClashVerge();
        return;

      case "quit-app":
        await this.bridge.quitApp();
        return;
    }
  }
}
