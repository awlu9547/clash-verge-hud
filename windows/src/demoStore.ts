import type {
  AppLanguage,
  DemoInitialStage,
  DisplayStage,
  DockAnchor,
  HUDSettings,
  HandleAlertMode,
  HudSnapshot,
  LaneGroupItem,
  ProxyRegion,
  RerouteScope,
  RouteLane,
  RouteSimulationResult,
  RuleOverride
} from "./contracts.ts";
import { defaultHudSettings } from "./contracts.ts";
import { isChineseLanguage, laneDisplayName, t } from "./i18n.ts";

export interface DemoQueryOptions {
  enabled: boolean;
  language: AppLanguage;
  initialStage: DemoInitialStage;
  threeLaneMode: boolean;
  appearance: "dark" | "light";
  pinned: boolean;
  alertOverride: HandleAlertMode | null;
}

const VALID_STAGES: readonly DemoInitialStage[] = [
  "pill",
  "peek",
  "drawer",
  "nodes",
  "sim",
  "rules",
  "settings"
];

const VALID_ALERTS: readonly HandleAlertMode[] = [
  "none",
  "leakRed",
  "ipDriftRed",
  "guardDegradedRed",
  "staticDownRed",
  "quotaAmber"
];

export function parseDemoQueryString(search: string): DemoQueryOptions {
  const params = new URLSearchParams(search.startsWith("?") ? search.slice(1) : search);
  const langRaw = (params.get("lang") ?? "en").toLowerCase();
  const language: AppLanguage =
    langRaw === "zh" || langRaw === "zh-hans" || langRaw === "zh-cn"
      ? "zh-Hans"
      : langRaw === "system"
        ? "system"
        : "en";

  const stageRaw = (params.get("stage") ?? "drawer").toLowerCase() as DemoInitialStage;
  const initialStage: DemoInitialStage = VALID_STAGES.includes(stageRaw) ? stageRaw : "drawer";

  const modeRaw = (params.get("mode") ?? "3lane").toLowerCase();
  const threeLaneMode = modeRaw !== "2lane";

  const appearanceRaw = (params.get("appearance") ?? "dark").toLowerCase();
  const appearance: "dark" | "light" = appearanceRaw === "light" ? "light" : "dark";

  const alertRaw = params.get("alert") as HandleAlertMode | null;
  const alertOverride = alertRaw && VALID_ALERTS.includes(alertRaw) ? alertRaw : null;

  return {
    enabled: params.get("demo") !== "0",
    language,
    initialStage,
    threeLaneMode,
    appearance,
    pinned: params.get("pinned") === "1" || initialStage !== "pill",
    alertOverride
  };
}

export function extractQueryableHost(rawInput: string): string | null {
  const trimmed = rawInput.trim();
  if (!trimmed || /\s/.test(trimmed)) return null;

  let working = trimmed;
  const schemeIdx = working.indexOf("://");
  if (schemeIdx > 0) {
    const prefix = working.slice(0, schemeIdx);
    if (/^[a-zA-Z0-9+.-]+$/.test(prefix)) {
      working = working.slice(schemeIdx + 3);
    }
  }
  const cutIdx = working.search(/[/?#]/);
  if (cutIdx >= 0) working = working.slice(0, cutIdx);
  const atIdx = working.lastIndexOf("@");
  if (atIdx >= 0) working = working.slice(atIdx + 1);

  if (working.startsWith("[")) {
    const closeIdx = working.indexOf("]");
    if (closeIdx > 1) working = working.slice(1, closeIdx);
  } else {
    const colonParts = working.split(":");
    if (colonParts.length === 2 && /^\d+$/.test(colonParts[1])) {
      working = colonParts[0];
    }
  }

  working = working.replace(/\.+$/, "").toLowerCase();
  if (!working) return null;

  if (working === "localhost" || isIPv4(working) || isIPv6(working)) {
    return working;
  }

  if (!working.includes(".") || working.includes("..")) return null;
  const labels = working.split(".");
  if (labels.length < 2) return null;
  for (const label of labels) {
    if (!label || label.startsWith("-") || label.endsWith("-") || !/^[a-z0-9_-]+$/.test(label)) {
      return null;
    }
  }
  const tld = labels[labels.length - 1];
  if (tld.length < 2 || !/[a-z]/.test(tld)) return null;
  return working;
}

function isIPv4(s: string): boolean {
  const parts = s.split(".");
  if (parts.length !== 4) return false;
  return parts.every((p) => /^\d{1,3}$/.test(p) && Number(p) >= 0 && Number(p) <= 255);
}

function isIPv6(s: string): boolean {
  return s.includes(":") && /^[0-9a-f:]+$/i.test(s);
}

function isLoopback(host: string): boolean {
  return host === "localhost" || host === "::1" || host.startsWith("127.");
}

function demoInitialDisplayStage(stage: DemoInitialStage): DisplayStage {
  if (stage === "pill") return "pill";
  if (stage === "peek") return "peek";
  return "drawer";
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

export class DemoStore {
  private snap: HudSnapshot;
  private undoStack: Array<{ overrides: RuleOverride[]; desc: string }> = [];
  private listeners: Array<(snap: HudSnapshot) => void> = [];

  constructor(options: DemoQueryOptions) {
    this.snap = this.buildInitialSnapshot(options);
  }

  subscribe(listener: (snap: HudSnapshot) => void): () => void {
    this.listeners.push(listener);
    return () => {
      this.listeners = this.listeners.filter((fn) => fn !== listener);
    };
  }

  private emit(): void {
    const copy = this.getSnapshot();
    for (const fn of this.listeners) fn(copy);
  }

  getSnapshot(): HudSnapshot {
    return structuredClone(this.snap);
  }

  setStage(stage: DisplayStage): HudSnapshot {
    this.snap.stage = stage;
    this.emit();
    return this.getSnapshot();
  }

  setDockAnchor(anchor: DockAnchor): HudSnapshot {
    this.snap.dockAnchor = { ...anchor };
    this.emit();
    return this.getSnapshot();
  }

  updateSettings(next: HUDSettings): HudSnapshot {
    this.snap.settings = { ...next };
    const isZh = isChineseLanguage(next.appLanguage);
    this.snap.dedicatedLaneDisplayName =
      next.dedicatedLaneLabel.trim() || t(isZh, "Dedicated", "专属出口");
    if (!next.enableDedicatedLane) {
      this.snap.dedicatedItems = [];
      this.snap.isExitIpDrifted = false;
      this.snap.isStaticIpUnhealthy = false;
    }
    this.recomputeAlertMode();
    this.emit();
    return this.getSnapshot();
  }

  setAutostartEnabled(enabled: boolean): HudSnapshot {
    this.snap.autostartEnabled = enabled;
    this.emit();
    return this.getSnapshot();
  }

  selectProxyNode(nodeName: string): HudSnapshot {
    this.snap.quota.activeNode = nodeName;
    for (const node of this.snap.proxyNodes) {
      node.isCurrent = node.name === nodeName;
    }
    const found = this.snap.proxyNodes.find((n) => n.name === nodeName);
    this.snap.currentActiveNodeDelayMs = found?.delayMs ?? null;
    const isZh = isChineseLanguage(this.snap.settings.appLanguage);
    this.snap.feedbackToast = {
      message: t(isZh, `Switched to ${nodeName}`, `已切换节点：${nodeName}`),
      isError: false,
      showUndo: false
    };
    this.emit();
    return this.getSnapshot();
  }

  testSingleNodeDelay(nodeName: string): HudSnapshot {
    const node = this.snap.proxyNodes.find((n) => n.name === nodeName);
    if (node) {
      node.delayMs = Math.max(24, (node.delayMs ?? 60) - 3);
      if (node.isCurrent) this.snap.currentActiveNodeDelayMs = node.delayMs;
    }
    this.emit();
    return this.getSnapshot();
  }

  testRegionNodeDelays(region: ProxyRegion | null): HudSnapshot {
    for (const node of this.snap.proxyNodes) {
      if (!region || node.region === region) {
        node.delayMs = Math.max(22, (node.delayMs ?? 65) - 2);
      }
    }
    const cur = this.snap.proxyNodes.find((n) => n.isCurrent);
    if (cur) this.snap.currentActiveNodeDelayMs = cur.delayMs;
    const isZh = isChineseLanguage(this.snap.settings.appLanguage);
    this.snap.feedbackToast = {
      message: t(isZh, "Node latency benchmark complete.", "节点并发测速完成"),
      isError: false,
      showUndo: false
    };
    this.emit();
    return this.getSnapshot();
  }

  switchToFastestNode(region: ProxyRegion | null): HudSnapshot {
    const candidates = this.snap.proxyNodes.filter((n) => !region || n.region === region);
    candidates.sort((a, b) => (a.delayMs ?? 9999) - (b.delayMs ?? 9999));
    const best = candidates[0];
    if (best) {
      this.selectProxyNode(best.name);
      const isZh = isChineseLanguage(this.snap.settings.appLanguage);
      this.snap.feedbackToast = {
        message: t(
          isZh,
          `Switched to fastest: ${best.name} (${best.delayMs ?? 36} ms)`,
          `已切至最快节点：${best.name} (${best.delayMs ?? 36} ms)`
        ),
        isError: false,
        showUndo: false
      };
      this.emit();
    }
    return this.getSnapshot();
  }

  simulateRoute(rawQuery: string): RouteSimulationResult | null {
    const host = extractQueryableHost(rawQuery);
    if (!host) return null;

    const isZh = isChineseLanguage(this.snap.settings.appLanguage);
    const activeNode = this.snap.quota.activeNode;
    const existing =
      this.snap.managedOverrides.find(
        (r) =>
          (r.matchType === "domain" && r.value.toLowerCase() === host) ||
          (r.matchType === "domainSuffix" &&
            (host === r.value.toLowerCase() || host.endsWith(`.${r.value.toLowerCase()}`)))
      ) ?? null;

    if (isLoopback(host)) {
      return {
        queriedHost: host,
        predictedLane: "direct",
        isRejected: false,
        exitDisplay: "DIRECT",
        proxyChain: ["DIRECT"],
        matchedRuleText: t(isZh, "Loopback Address", "本机回环地址 (Loopback)"),
        ruleSourceLabel: t(isZh, "Kernel Loopback Direct", "系统内核回环直连"),
        notes: [],
        existingOverride: existing,
        canPresetRule: false,
        cannotPresetReason: t(
          isZh,
          "Loopback addresses always bypass Clash rules.",
          "本机回环地址始终直连，绕开 Clash 规则引擎，无需预设分流。"
        )
      };
    }

    if (host.startsWith("192.168.") || host.startsWith("10.")) {
      const cidr = host.startsWith("192.168.") ? "192.168.0.0/16" : "10.0.0.0/8";
      return {
        queriedHost: host,
        predictedLane: "direct",
        isRejected: false,
        exitDisplay: "DIRECT",
        proxyChain: ["DIRECT"],
        matchedRuleText: `TUN route-exclude (${cidr})`,
        ruleSourceLabel: t(isZh, "TUN Route Exclude (Bypasses Clash)", "TUN 底层路由排除（彻底绕开 Clash）"),
        notes: [],
        existingOverride: existing,
        canPresetRule: false,
        cannotPresetReason: t(
          isZh,
          "Excluded from TUN routing; bypasses Clash rules.",
          "该地址在 TUN 路由排除名单内，绕开 Clash 规则引擎，无需预设分流。"
        )
      };
    }

    if (this.snap.mountStatus === "ready" && existing) {
      const lane = existing.lane;
      const chain =
        lane === "direct"
          ? ["DIRECT"]
          : lane === "dedicated"
            ? ["Residential-JP"]
            : ["Proxy", activeNode];
      return {
        queriedHost: host,
        predictedLane: lane,
        isRejected: false,
        exitDisplay: chain[chain.length - 1],
        proxyChain: chain,
        matchedRuleText: formatRuleLine(existing),
        ruleSourceLabel: t(
          isZh,
          `ClashVergeHUD Top Rule (cvh-${lane})`,
          `ClashVergeHUD 置顶规则 (cvh-${lane})`
        ),
        notes:
          lane === "dedicated" && this.snap.settings.dedicatedBlockUDP
            ? [t(isZh, "UDP blocked (prevents QUIC IP leaks)", "同步封禁 UDP（防 QUIC 漏真实 IP）")]
            : [],
        existingOverride: existing,
        canPresetRule: true,
        cannotPresetReason: null
      };
    }

    const demoRules: Array<{ suffix: string; lane: RouteLane; idx: number; exit: string }> = [
      { suffix: "openai.com", lane: "dedicated", idx: 13, exit: "Residential-JP" },
      { suffix: "anthropic.com", lane: "dedicated", idx: 19, exit: "Residential-JP" },
      { suffix: "perplexity.ai", lane: "proxy", idx: 142, exit: activeNode },
      { suffix: "github.com", lane: "proxy", idx: 189, exit: activeNode },
      { suffix: "microsoft.com", lane: "direct", idx: 421, exit: "DIRECT" }
    ];

    for (const r of demoRules) {
      if (host === r.suffix || host.endsWith(`.${r.suffix}`)) {
        const lane =
          r.lane === "dedicated" && !this.snap.settings.enableDedicatedLane ? "proxy" : r.lane;
        const chain =
          lane === "direct"
            ? ["DIRECT"]
            : lane === "dedicated"
              ? ["Residential-JP"]
              : ["Proxy", activeNode];
        return {
          queriedHost: host,
          predictedLane: lane,
          isRejected: false,
          exitDisplay: chain[chain.length - 1],
          proxyChain: chain,
          matchedRuleText: `DomainSuffix, ${r.suffix}`,
          ruleSourceLabel: t(isZh, `Live Mihomo Rules (#${r.idx})`, `Clash 实时规则表 (#${r.idx})`),
          notes: [],
          existingOverride: existing,
          canPresetRule: true,
          cannotPresetReason: null
        };
      }
    }

    return {
      queriedHost: host,
      predictedLane: "proxy",
      isRejected: false,
      exitDisplay: activeNode,
      proxyChain: ["Proxy", activeNode],
      matchedRuleText: "Match",
      ruleSourceLabel: t(isZh, "Clash Fallback Rule (#1000)", "Clash 兜底规则 (#1000)"),
      notes: [
        t(
          isZh,
          "Resolves to DIRECT if DNS returns a CN IP (GeoIP CN)",
          "若域名实际解析为国内 IP，将提前命中 GeoIP CN 走直连"
        )
      ],
      existingOverride: existing,
      canPresetRule: true,
      cannotPresetReason: null
    };
  }

  applyReroute(
    scope: RerouteScope,
    host: string,
    rawProcess: string,
    appName: string,
    targetLane: RouteLane
  ): HudSnapshot {
    const isZh = isChineseLanguage(this.snap.settings.appLanguage);
    const nowIso = new Date().toISOString();
    const isApp = scope === "app" || scope === "appPath";
    const value = isApp ? (rawProcess || `${appName}.exe`) : host.toLowerCase();
    const matchType = isApp ? "processName" : isIPv4(value) ? "ipCIDR" : "domain";
    const normalizedVal = matchType === "ipCIDR" && !value.includes("/") ? `${value}/32` : value;
    const rule: RuleOverride = {
      id: `${matchType}|${normalizedVal.toLowerCase()}`,
      matchType,
      value: normalizedVal,
      displayLabel: isApp ? appName : host,
      lane: targetLane,
      createdAt: nowIso,
      updatedAt: nowIso
    };

    const prev = structuredClone(this.snap.managedOverrides);
    const laneName = laneDisplayName(this.snap, targetLane, isZh);
    const desc = t(isZh, `Routed ${rule.displayLabel} → ${laneName}`, `已将 ${rule.displayLabel} 改走 ${laneName}`);
    this.undoStack.push({ overrides: prev, desc });

    const filtered = this.snap.managedOverrides.filter((r) => r.id !== rule.id);
    this.snap.managedOverrides = [rule, ...filtered];
    this.snap.totalRulesCount = this.snap.managedOverrides.length + this.snap.clashBaseRules.length;
    this.snap.canUndo = this.undoStack.length > 0;
    this.snap.latestUndoDescription = desc;

    // Move matching live demo rows across lanes
    const allItems = [
      ...this.snap.dedicatedItems,
      ...this.snap.proxyItems,
      ...this.snap.directItems
    ];
    this.snap.dedicatedItems = [];
    this.snap.proxyItems = [];
    this.snap.directItems = [];
    for (const item of allItems) {
      const hit = isApp
        ? item.rawProcess.toLowerCase() === value.toLowerCase() || item.appName === appName
        : item.primaryDomain.toLowerCase() === host.toLowerCase();
      if (hit) {
        item.lane = targetLane;
        item.tag = "HUD Rule";
        item.isLeak = false;
        item.exitNode =
          targetLane === "direct"
            ? "DIRECT"
            : targetLane === "dedicated"
              ? "Residential-JP"
              : this.snap.quota.activeNode;
      }
      if (item.lane === "dedicated") this.snap.dedicatedItems.push(item);
      else if (item.lane === "proxy") this.snap.proxyItems.push(item);
      else this.snap.directItems.push(item);
    }

    this.recomputeAlertMode();
    this.snap.feedbackToast = { message: desc, isError: false, showUndo: true };
    this.emit();
    return this.getSnapshot();
  }

  deleteManagedOverride(id: string): HudSnapshot {
    const isZh = isChineseLanguage(this.snap.settings.appLanguage);
    const target = this.snap.managedOverrides.find((r) => r.id === id);
    if (!target) return this.getSnapshot();
    const prev = structuredClone(this.snap.managedOverrides);
    const desc = t(isZh, `Removed rule ${target.displayLabel}`, `已删除规则：${target.displayLabel}`);
    this.undoStack.push({ overrides: prev, desc });
    this.snap.managedOverrides = this.snap.managedOverrides.filter((r) => r.id !== id);
    this.snap.totalRulesCount = this.snap.managedOverrides.length + this.snap.clashBaseRules.length;
    this.snap.canUndo = true;
    this.snap.latestUndoDescription = desc;
    this.snap.feedbackToast = { message: desc, isError: false, showUndo: true };
    this.emit();
    return this.getSnapshot();
  }

  undoLastRuleAction(): HudSnapshot {
    const isZh = isChineseLanguage(this.snap.settings.appLanguage);
    const top = this.undoStack.pop();
    if (!top) return this.getSnapshot();
    this.snap.managedOverrides = top.overrides;
    this.snap.totalRulesCount = this.snap.managedOverrides.length + this.snap.clashBaseRules.length;
    this.snap.canUndo = this.undoStack.length > 0;
    this.snap.latestUndoDescription = this.undoStack[this.undoStack.length - 1]?.desc ?? null;
    this.snap.recentAutoHeal = null;
    this.snap.feedbackToast = {
      message: t(isZh, `Undone: ${top.desc}`, `已撤销：${top.desc}`),
      isError: false,
      showUndo: this.snap.canUndo
    };
    this.emit();
    return this.getSnapshot();
  }

  dismissToast(): HudSnapshot {
    this.snap.feedbackToast = null;
    this.emit();
    return this.getSnapshot();
  }

  dismissRecentAutoHeal(): HudSnapshot {
    this.snap.recentAutoHeal = null;
    this.emit();
    return this.getSnapshot();
  }

  refreshQuotaNow(): HudSnapshot {
    const isZh = isChineseLanguage(this.snap.settings.appLanguage);
    this.snap.quota.lastSyncTimestamp = Math.floor(Date.now() / 1000);
    this.snap.feedbackToast = {
      message: t(isZh, "Subscription quota synced (demo).", "订阅余量已对账（演示模式）"),
      isError: false,
      showUndo: false
    };
    this.emit();
    return this.getSnapshot();
  }

  recheckStaticIpHealth(): HudSnapshot {
    const isZh = isChineseLanguage(this.snap.settings.appLanguage);
    this.snap.staticIpLatencyMs = 78;
    this.snap.isStaticIpUnhealthy = false;
    this.recomputeAlertMode();
    this.snap.feedbackToast = {
      message: t(isZh, "Dedicated exit reachable (78 ms).", "专属通道连通正常 (78 ms)"),
      isError: false,
      showUndo: false
    };
    this.emit();
    return this.getSnapshot();
  }

  recheckExitIp(): HudSnapshot {
    const isZh = isChineseLanguage(this.snap.settings.appLanguage);
    this.snap.detectedDedicatedExitIp = "203.0.113.10";
    this.snap.isExitIpDrifted = false;
    this.recomputeAlertMode();
    this.snap.feedbackToast = {
      message: t(isZh, "Exit IP verified: 203.0.113.10", "出口 IP 核验一致：203.0.113.10"),
      isError: false,
      showUndo: false
    };
    this.emit();
    return this.getSnapshot();
  }

  renewStaticIpCycle(): HudSnapshot {
    const isZh = isChineseLanguage(this.snap.settings.appLanguage);
    const today = new Date().toISOString().slice(0, 10);
    this.snap.settings.staticIPCycleStartISO = today;
    this.snap.feedbackToast = {
      message: t(isZh, "Static IP renewal cycle updated.", "专属 IP 续费周期已更新"),
      isError: false,
      showUndo: false
    };
    this.emit();
    return this.getSnapshot();
  }

  private recomputeAlertMode(): void {
    const leak =
      this.snap.proxyItems.find((i) => i.isLeak) ??
      this.snap.directItems.find((i) => i.isLeak) ??
      null;
    this.snap.activeLeakItem = leak;
    if (leak || this.snap.persistentAutoHealFailureLabel) {
      this.snap.alertMode = "leakRed";
    } else if (this.snap.isExitIpDrifted) {
      this.snap.alertMode = "ipDriftRed";
    } else if (this.snap.isGuardDegraded) {
      this.snap.alertMode = "guardDegradedRed";
    } else if (this.snap.isStaticIpUnhealthy) {
      this.snap.alertMode = "staticDownRed";
    } else if (
      this.snap.quotaGuardStatus.isLowQuota ||
      this.snap.quotaGuardStatus.isExpiringSoon ||
      this.snap.activeSpikeBanner !== null
    ) {
      this.snap.alertMode = "quotaAmber";
    } else {
      this.snap.alertMode = "none";
    }
  }

  private buildInitialSnapshot(options: DemoQueryOptions): HudSnapshot {
    const isZh = isChineseLanguage(options.language);
    const nowSec = Math.floor(Date.now() / 1000);
    const nowIso = new Date().toISOString();
    const nineDaysAgo = new Date(Date.now() - 9 * 86_400_000).toISOString().slice(0, 10);
    const cycleEnd = new Date(Date.now() + 21 * 86_400_000).toISOString().slice(0, 10);

    const settings: HUDSettings = {
      ...defaultHudSettings(),
      appLanguage: options.language,
      enableDedicatedLane: options.threeLaneMode,
      dedicatedProxyNames: options.threeLaneMode ? ["Residential-JP"] : [],
      dedicatedLaneLabel: options.threeLaneMode ? (isZh ? "静态 IP" : "Static JP") : "",
      enableHighRiskGuard: options.threeLaneMode,
      enableStaticIPHealthCheck: options.threeLaneMode,
      enableStaticIPExpiryAlert: options.threeLaneMode,
      staticIPCycleStartISO: options.threeLaneMode ? nineDaysAgo : "",
      hidePillInFullScreen: false
    };

    const dedicatedItems: LaneGroupItem[] = options.threeLaneMode
      ? [
          {
            id: "dedicated|ChatGPT",
            lane: "dedicated",
            appName: "ChatGPT",
            rawProcess: "ChatGPT.exe",
            sampleProcessPath: "C:\\Users\\alice\\AppData\\Local\\Programs\\ChatGPT\\ChatGPT.exe",
            inboundName: "tun",
            primaryDomain: "api.openai.com",
            domains: [
              {
                id: "d1",
                host: "api.openai.com",
                ruleSummary: "RuleSet (cvh-dedicated) -> Residential-JP",
                activeCount: 2,
                recentCount: 1,
                totalBytes: 11_400_000
              },
              {
                id: "d2",
                host: "chatgpt.com",
                ruleSummary: "DomainSuffix (chatgpt.com) -> Residential-JP",
                activeCount: 1,
                recentCount: 0,
                totalBytes: 4_120_000
              }
            ],
            activeCount: 3,
            recentCount: 1,
            totalBytes: 15_520_000,
            tag: "HUD Rule",
            isShortLivedOnly: false,
            isLeak: false,
            isFallback: false,
            isCurrentApp: false,
            isDedicatedListener: false,
            isTunBypassed: false,
            matchedRuleHint: "RuleSet (cvh-dedicated)",
            exitNode: "Residential-JP",
            spikeBytesInWindow: 0
          },
          {
            id: "dedicated|Claude",
            lane: "dedicated",
            appName: "Claude",
            rawProcess: "Claude.exe",
            sampleProcessPath: "C:\\Users\\alice\\AppData\\Local\\AnthropicClaude\\Claude.exe",
            inboundName: "tun",
            primaryDomain: "api.anthropic.com",
            domains: [
              {
                id: "d3",
                host: "api.anthropic.com",
                ruleSummary: "RuleSet (cvh-dedicated) -> Residential-JP",
                activeCount: 2,
                recentCount: 0,
                totalBytes: 8_940_000
              }
            ],
            activeCount: 2,
            recentCount: 0,
            totalBytes: 8_940_000,
            tag: "Rule Set",
            isShortLivedOnly: false,
            isLeak: false,
            isFallback: false,
            isCurrentApp: false,
            isDedicatedListener: false,
            isTunBypassed: false,
            matchedRuleHint: "RuleSet (cvh-dedicated)",
            exitNode: "Residential-JP",
            spikeBytesInWindow: 0
          }
        ]
      : [];

    const proxyItems: LaneGroupItem[] = [
      {
        id: "proxy|Cursor",
        lane: "proxy",
        appName: "Cursor",
        rawProcess: "Cursor.exe",
        sampleProcessPath: "C:\\Users\\alice\\AppData\\Local\\Programs\\cursor\\Cursor.exe",
        inboundName: "tun",
        primaryDomain: "api2.cursor.sh",
        domains: [
          {
            id: "p1",
            host: "api2.cursor.sh",
            ruleSummary: "DomainSuffix (cursor.sh) -> Tokyo IEPL-01",
            activeCount: 4,
            recentCount: 1,
            totalBytes: 38_400_000
          },
          {
            id: "p2",
            host: "marketplace.visualstudio.com",
            ruleSummary: "DomainSuffix (visualstudio.com) -> Tokyo IEPL-01",
            activeCount: 1,
            recentCount: 0,
            totalBytes: 6_250_000
          }
        ],
        activeCount: 5,
        recentCount: 1,
        totalBytes: 44_650_000,
        tag: "Domain",
        isShortLivedOnly: false,
        isLeak: false,
        isFallback: false,
        isCurrentApp: true,
        isDedicatedListener: false,
        isTunBypassed: false,
        matchedRuleHint: "DomainSuffix (cursor.sh)",
        exitNode: "Tokyo IEPL-01",
        spikeBytesInWindow: 0
      },
      {
        id: "proxy|Chrome|github.com",
        lane: "proxy",
        appName: "Chrome · github.com",
        rawProcess: "chrome.exe",
        sampleProcessPath: "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
        inboundName: "tun",
        primaryDomain: "github.com",
        domains: [
          {
            id: "p3",
            host: "github.com",
            ruleSummary: "DomainSuffix (github.com) -> Tokyo IEPL-01",
            activeCount: 3,
            recentCount: 1,
            totalBytes: 62_100_000
          },
          {
            id: "p4",
            host: "objects.githubusercontent.com",
            ruleSummary: "DomainSuffix (githubusercontent.com) -> Tokyo IEPL-01",
            activeCount: 1,
            recentCount: 0,
            totalBytes: 9_800_000
          }
        ],
        activeCount: 4,
        recentCount: 1,
        totalBytes: 71_900_000,
        tag: "Domain",
        isShortLivedOnly: false,
        isLeak: false,
        isFallback: false,
        isCurrentApp: false,
        isDedicatedListener: false,
        isTunBypassed: false,
        matchedRuleHint: "DomainSuffix (github.com)",
        exitNode: "Tokyo IEPL-01",
        spikeBytesInWindow: 0
      },
      {
        id: "proxy|Spotify",
        lane: "proxy",
        appName: "Spotify",
        rawProcess: "Spotify.exe",
        sampleProcessPath: "C:\\Users\\alice\\AppData\\Roaming\\Spotify\\Spotify.exe",
        inboundName: "tun",
        primaryDomain: "ap-gew4.spotify.com",
        domains: [
          {
            id: "p5",
            host: "ap-gew4.spotify.com",
            ruleSummary: "RuleSet (media) -> Tokyo IEPL-01",
            activeCount: 2,
            recentCount: 0,
            totalBytes: 128_400_000
          }
        ],
        activeCount: 2,
        recentCount: 0,
        totalBytes: 128_400_000,
        tag: "Rule Set",
        isShortLivedOnly: false,
        isLeak: false,
        isFallback: false,
        isCurrentApp: false,
        isDedicatedListener: false,
        isTunBypassed: false,
        matchedRuleHint: "RuleSet (media)",
        exitNode: "Tokyo IEPL-01",
        spikeBytesInWindow: 0
      }
    ];

    const directItems: LaneGroupItem[] = [
      {
        id: "direct|Edge|microsoft.com",
        lane: "direct",
        appName: "Edge · microsoft.com",
        rawProcess: "msedge.exe",
        sampleProcessPath: "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe",
        inboundName: "tun",
        primaryDomain: "cdn.microsoft.com",
        domains: [
          {
            id: "r1",
            host: "cdn.microsoft.com",
            ruleSummary: "RuleSet (cvh-direct) -> DIRECT",
            activeCount: 2,
            recentCount: 0,
            totalBytes: 24_600_000
          }
        ],
        activeCount: 2,
        recentCount: 0,
        totalBytes: 24_600_000,
        tag: "HUD Rule",
        isShortLivedOnly: false,
        isLeak: false,
        isFallback: false,
        isCurrentApp: false,
        isDedicatedListener: false,
        isTunBypassed: false,
        matchedRuleHint: "RuleSet (cvh-direct)",
        exitNode: "DIRECT",
        spikeBytesInWindow: 0
      },
      {
        id: "direct|Windows System",
        lane: "direct",
        appName: "Windows System",
        rawProcess: "svchost.exe",
        sampleProcessPath: "",
        inboundName: "tun",
        primaryDomain: "time.windows.com",
        domains: [
          {
            id: "r2",
            host: "time.windows.com",
            ruleSummary: "GeoIP (CN) -> DIRECT",
            activeCount: 2,
            recentCount: 1,
            totalBytes: 5_320_000
          }
        ],
        activeCount: 2,
        recentCount: 1,
        totalBytes: 5_320_000,
        tag: "GeoIP",
        isShortLivedOnly: false,
        isLeak: false,
        isFallback: false,
        isCurrentApp: false,
        isDedicatedListener: false,
        isTunBypassed: false,
        matchedRuleHint: "GeoIP",
        exitNode: "DIRECT",
        spikeBytesInWindow: 0
      }
    ];

    const managedOverrides: RuleOverride[] = [
      ...(options.threeLaneMode
        ? [
            {
              id: "domain|api.openai.com",
              matchType: "domain" as const,
              value: "api.openai.com",
              displayLabel: "api.openai.com",
              lane: "dedicated" as const,
              createdAt: nowIso,
              updatedAt: nowIso
            }
          ]
        : []),
      {
        id: "processName|cursor.exe",
        matchType: "processName",
        value: "Cursor.exe",
        displayLabel: "Cursor",
        lane: "proxy",
        createdAt: nowIso,
        updatedAt: nowIso
      },
      {
        id: "domain|cdn.microsoft.com",
        matchType: "domain",
        value: "cdn.microsoft.com",
        displayLabel: "cdn.microsoft.com",
        lane: "direct",
        createdAt: nowIso,
        updatedAt: nowIso
      }
    ];

    const clashBaseRules = [
      ...(options.threeLaneMode
        ? [
            {
              id: "base-1",
              pattern: "DOMAIN-SUFFIX,openai.com",
              lane: "dedicated" as const,
              source: "Clash Profile",
              overrideId: null
            },
            {
              id: "base-2",
              pattern: "DOMAIN-SUFFIX,anthropic.com",
              lane: "dedicated" as const,
              source: "Clash Profile",
              overrideId: null
            }
          ]
        : []),
      {
        id: "base-3",
        pattern: "DOMAIN-SUFFIX,github.com",
        lane: "proxy" as const,
        source: "Clash Profile",
        overrideId: null
      },
      {
        id: "base-4",
        pattern: "DOMAIN-SUFFIX,perplexity.ai",
        lane: "proxy" as const,
        source: "Clash Profile",
        overrideId: null
      },
      {
        id: "base-5",
        pattern: "GEOIP,CN",
        lane: "direct" as const,
        source: "Clash Profile",
        overrideId: null
      }
    ];

    const snap: HudSnapshot = {
      appVersion: "1.0.0",
      demo: {
        enabled: options.enabled,
        initialStage: options.initialStage,
        appearance: options.appearance,
        pinned: options.pinned
      },
      stage: demoInitialDisplayStage(options.initialStage),
      dockAnchor: { dockedLeft: false, centerYRatio: 0.14 },
      backdropMode: "fallback",
      settings,
      autostartEnabled: false,
      isConnected: true,
      lastPollError: null,
      quota: {
        profileName: "Cloud",
        activeNode: "Tokyo IEPL-01",
        uploadBytes: 38 * 1_073_741_824,
        downloadBytes: 256_700_000_000,
        totalBytes: 500 * 1_073_741_824,
        expireTimestamp: nowSec + 24 * 86_400,
        lastSyncTimestamp: nowSec - 120,
        syncSourceLabel: "Verified"
      },
      hasSubscriptionUrl: false,
      isRefreshingQuota: false,
      uploadSpeedBps: 38_400,
      downloadSpeedBps: 2_640_000,
      mainSelectorGroupName: "Proxy",
      proxyLaneShortName: "Cloud",
      dedicatedLaneDisplayName: settings.dedicatedLaneLabel || t(isZh, "Dedicated", "专属出口"),
      availableSelectorGroups: ["Proxy", "Streaming"],
      availableDedicatedProxyCandidates: ["Residential-JP"],
      primaryDedicatedProxyName: options.threeLaneMode ? "Residential-JP" : null,
      proxyNodes: [
        { name: "Tokyo IEPL-01", nodeType: "Shadowsocks", isCurrent: true, region: "JP", isFree: false, delayMs: 48, isTesting: false },
        { name: "Tokyo IEPL-02", nodeType: "Shadowsocks", isCurrent: false, region: "JP", isFree: false, delayMs: 54, isTesting: false },
        { name: "Osaka-01", nodeType: "Shadowsocks", isCurrent: false, region: "JP", isFree: false, delayMs: 69, isTesting: false },
        { name: "Hong Kong-01", nodeType: "Shadowsocks", isCurrent: false, region: "HK", isFree: false, delayMs: 36, isTesting: false },
        { name: "Singapore-01", nodeType: "Shadowsocks", isCurrent: false, region: "SG", isFree: false, delayMs: 62, isTesting: false },
        { name: "Silicon Valley-01", nodeType: "Shadowsocks", isCurrent: false, region: "US", isFree: false, delayMs: 138, isTesting: false },
        { name: "London-01", nodeType: "Shadowsocks", isCurrent: false, region: "UK", isFree: false, delayMs: 196, isTesting: false }
      ],
      availableRegions: ["JP", "HK", "SG", "US", "UK"],
      currentActiveNodeDelayMs: 48,
      isSwitchingProxyNode: false,
      switchingNodeName: null,
      isBatchTestingDelays: false,
      isAutoSelectingFastestNode: false,
      dedicatedItems,
      proxyItems,
      directItems,
      innerFilteredCount: 1,
      rejectedCount: 4,
      managedOverrides,
      clashBaseRules,
      totalRulesCount: managedOverrides.length + clashBaseRules.length,
      bypassSummary: {
        systemBypassDomains: ["localhost", "127.*", "10.*", "192.168.*", "*.local"],
        tunExcludedCidrs: ["192.168.0.0/16", "10.0.0.0/8"],
        tunExcludedRawCidrs: ["192.168.0.0/16", "10.0.0.0/8"],
        fakeIpFilters: ["*.lan", "time.windows.com"],
        dedicatedListeners: []
      },
      mountStatus: "ready",
      activeScriptIsGlobalFallback: false,
      isMountedScriptOutdated: false,
      loopbackListening: true,
      loopbackError: null,
      isApplyingRuleChange: false,
      canUndo: false,
      latestUndoDescription: null,
      alertMode: options.alertOverride ?? "none",
      quotaGuardStatus: {
        isLowQuota: options.alertOverride === "quotaAmber",
        isExpiringSoon: false,
        daysUntilExpiry: 24,
        staticIpStatus: options.threeLaneMode
          ? {
              cycleStartIso: nineDaysAgo,
              cycleEndIso: cycleEnd,
              endDateShortText: cycleEnd.slice(5),
              daysRemaining: 21,
              isWarningSoon: false,
              isExpired: false,
              needsAliveProbeForRollover: false
            }
          : null
      },
      activeLeakItem: null,
      persistentAutoHealFailureLabel: null,
      isGuardDegraded: options.alertOverride === "guardDegradedRed",
      guardDegradedSummary:
        options.alertOverride === "guardDegradedRed"
          ? t(isZh, "Guard degraded · Mount required", "防护已断 · 规则集未就绪")
          : null,
      isStaticIpUnhealthy: options.alertOverride === "staticDownRed",
      staticIpLatencyMs: options.alertOverride === "staticDownRed" ? -1 : options.threeLaneMode ? 82 : null,
      isProbingStaticIpHealth: false,
      isExitIpDrifted: options.alertOverride === "ipDriftRed",
      detectedDedicatedExitIp:
        options.alertOverride === "ipDriftRed" ? "198.51.100.77" : "203.0.113.10",
      exitIpProbeError: null,
      autoDetectedExitProbeProxy: "http://127.0.0.1:17897",
      isProbingExitIp: false,
      activeSpikeBanner: null,
      recentAutoHeal: null,
      feedbackToast: null
    };

    if (options.alertOverride === "leakRed" && snap.proxyItems.length > 0) {
      snap.proxyItems[0].isLeak = true;
      snap.proxyItems[0].tag = "Leak";
      snap.activeLeakItem = snap.proxyItems[0];
    }
    if (options.alertOverride === "ipDriftRed") {
      snap.settings.enableExitIPDriftCheck = true;
      snap.settings.expectedDedicatedExitIP = "203.0.113.10";
    }

    return snap;
  }
}
