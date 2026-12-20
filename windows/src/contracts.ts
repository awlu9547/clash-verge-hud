export type AppLanguage = "system" | "en" | "zh-Hans";

export type RouteLane = "dedicated" | "proxy" | "direct";

export type OverrideMatchType =
  | "domain"
  | "domainSuffix"
  | "ipCIDR"
  | "processPathRegex"
  | "processName";

export type DisplayStage = "pill" | "peek" | "drawer";

export type DemoInitialStage =
  | "pill"
  | "peek"
  | "drawer"
  | "nodes"
  | "sim"
  | "rules"
  | "settings";

export type WindowBackdropMode = "mica" | "acrylic" | "fallback";

export type HandleAlertMode =
  | "none"
  | "leakRed"
  | "ipDriftRed"
  | "guardDegradedRed"
  | "staticDownRed"
  | "quotaAmber";

export type RuleMountStatus = "notMounted" | "mountedPendingReload" | "ready";

export type RerouteScope = "domain" | "app" | "appPath";

export type ProxyRegion = "JP" | "HK" | "SG" | "US" | "TW" | "KR" | "UK" | "DE";

export interface HUDSettings {
  settingsSchemaVersion: 2;
  appLanguage: AppLanguage;
  enableDedicatedLane: boolean;
  dedicatedProxyNames: string[];
  dedicatedLaneLabel: string;
  dedicatedBlockUDP: boolean;
  mainSelectorGroupOverride: string;
  preferredRegionFilter: string;
  customSocketPath: string;
  enableHighRiskGuard: boolean;
  autoPullbackHighRiskLeaks: boolean;
  strictKillUnresolvedLeaks: boolean;
  highRiskKeywords: string[];
  enableExitIPDriftCheck: boolean;
  expectedDedicatedExitIP: string;
  dedicatedExitProbeProxy: string;
  enableQuotaAlert: boolean;
  lowQuotaPercentThreshold: number;
  lowQuotaGBThreshold: number;
  expiryWarningDays: number;
  enableSpikeAlert: boolean;
  spikeWindowSeconds: number;
  spikeThresholdMB: number;
  enableStaticIPExpiryAlert: boolean;
  staticIPCycleStartISO: string;
  staticIPCycleDays: number;
  staticIPWarningDays: number;
  staticIPAutoRolloverIfAlive: boolean;
  enableStaticIPHealthCheck: boolean;
  hidePillInFullScreen: boolean;
  quietEdgePeekingMode: boolean;
}

export interface RuleOverride {
  id: string;
  matchType: OverrideMatchType;
  value: string;
  displayLabel: string;
  lane: RouteLane;
  createdAt: string;
  updatedAt: string;
}

export interface QuotaInfo {
  profileName: string;
  activeNode: string;
  uploadBytes: number;
  downloadBytes: number;
  totalBytes: number;
  expireTimestamp: number | null;
  lastSyncTimestamp: number | null;
  syncSourceLabel: string;
}

export interface ConnectionDomainDetail {
  id: string;
  host: string;
  ruleSummary: string;
  activeCount: number;
  recentCount: number;
  totalBytes: number;
}

export interface LaneGroupItem {
  id: string;
  lane: RouteLane;
  appName: string;
  rawProcess: string;
  sampleProcessPath: string;
  inboundName: string;
  primaryDomain: string;
  domains: ConnectionDomainDetail[];
  activeCount: number;
  recentCount: number;
  totalBytes: number;
  tag: string;
  isShortLivedOnly: boolean;
  isLeak: boolean;
  isFallback: boolean;
  isCurrentApp: boolean;
  isDedicatedListener: boolean;
  isTunBypassed: boolean;
  matchedRuleHint: string;
  exitNode: string;
  spikeBytesInWindow: number;
}

export interface ProxyNodeItem {
  name: string;
  nodeType: string;
  isCurrent: boolean;
  region: ProxyRegion | null;
  isFree: boolean;
  delayMs: number | null;
  isTesting: boolean;
}

export interface UnifiedRuleItem {
  id: string;
  pattern: string;
  lane: RouteLane;
  source: string;
  overrideId: string | null;
}

export interface DedicatedListenerInfo {
  name: string;
  port: number;
  proxy: string;
}

export interface BypassSummary {
  systemBypassDomains: string[];
  tunExcludedCidrs: string[];
  tunExcludedRawCidrs: string[];
  fakeIpFilters: string[];
  dedicatedListeners: DedicatedListenerInfo[];
}

export interface StaticIpExpiryStatus {
  cycleStartIso: string;
  cycleEndIso: string;
  endDateShortText: string;
  daysRemaining: number;
  isWarningSoon: boolean;
  isExpired: boolean;
  needsAliveProbeForRollover: boolean;
}

export interface QuotaGuardStatus {
  isLowQuota: boolean;
  isExpiringSoon: boolean;
  daysUntilExpiry: number | null;
  staticIpStatus: StaticIpExpiryStatus | null;
}

export interface ActionFeedbackToast {
  message: string;
  isError: boolean;
  showUndo: boolean;
}

export interface SpikeBannerInfo {
  appName: string;
  bytes: number;
}

export interface RecentAutoHealInfo {
  targetLabel: string;
  canUndo: boolean;
}

export interface DemoUiHint {
  enabled: boolean;
  initialStage: DemoInitialStage;
  appearance: string | null;
  pinned: boolean;
}

export interface DockAnchor {
  dockedLeft: boolean;
  centerYRatio: number;
}

export interface RouteSimulationResult {
  queriedHost: string;
  predictedLane: RouteLane | null;
  isRejected: boolean;
  exitDisplay: string;
  proxyChain: string[];
  matchedRuleText: string;
  ruleSourceLabel: string;
  notes: string[];
  existingOverride: RuleOverride | null;
  canPresetRule: boolean;
  cannotPresetReason: string | null;
}

export interface HudSnapshot {
  appVersion: string;
  demo: DemoUiHint;
  stage: DisplayStage;
  dockAnchor: DockAnchor;
  backdropMode: WindowBackdropMode;
  settings: HUDSettings;
  autostartEnabled: boolean;
  isConnected: boolean;
  lastPollError: string | null;
  quota: QuotaInfo;
  hasSubscriptionUrl: boolean;
  isRefreshingQuota: boolean;
  uploadSpeedBps: number;
  downloadSpeedBps: number;
  mainSelectorGroupName: string;
  proxyLaneShortName: string;
  dedicatedLaneDisplayName: string;
  availableSelectorGroups: string[];
  availableDedicatedProxyCandidates: string[];
  primaryDedicatedProxyName: string | null;
  proxyNodes: ProxyNodeItem[];
  availableRegions: ProxyRegion[];
  currentActiveNodeDelayMs: number | null;
  isSwitchingProxyNode: boolean;
  switchingNodeName: string | null;
  isBatchTestingDelays: boolean;
  isAutoSelectingFastestNode: boolean;
  dedicatedItems: LaneGroupItem[];
  proxyItems: LaneGroupItem[];
  directItems: LaneGroupItem[];
  innerFilteredCount: number;
  rejectedCount: number;
  managedOverrides: RuleOverride[];
  clashBaseRules: UnifiedRuleItem[];
  totalRulesCount: number;
  bypassSummary: BypassSummary;
  mountStatus: RuleMountStatus;
  activeScriptIsGlobalFallback: boolean;
  isMountedScriptOutdated: boolean;
  loopbackListening: boolean;
  loopbackError: string | null;
  isApplyingRuleChange: boolean;
  canUndo: boolean;
  latestUndoDescription: string | null;
  alertMode: HandleAlertMode;
  quotaGuardStatus: QuotaGuardStatus;
  activeLeakItem: LaneGroupItem | null;
  persistentAutoHealFailureLabel: string | null;
  isGuardDegraded: boolean;
  guardDegradedSummary: string | null;
  isStaticIpUnhealthy: boolean;
  staticIpLatencyMs: number | null;
  isProbingStaticIpHealth: boolean;
  isExitIpDrifted: boolean;
  detectedDedicatedExitIp: string | null;
  exitIpProbeError: string | null;
  autoDetectedExitProbeProxy: string | null;
  isProbingExitIp: boolean;
  activeSpikeBanner: SpikeBannerInfo | null;
  recentAutoHeal: RecentAutoHealInfo | null;
  feedbackToast: ActionFeedbackToast | null;
}

export const DEFAULT_HIGH_RISK_KEYWORDS: readonly string[] = [
  "openai.com",
  "chatgpt.com",
  "oaistatic.com",
  "oaiusercontent.com",
  "claude.ai",
  "anthropic.com",
  "gemini.google.com",
  "chatgpt.app",
  "claude.app"
];

export function defaultHudSettings(): HUDSettings {
  return {
    settingsSchemaVersion: 2,
    appLanguage: "system",
    enableDedicatedLane: false,
    dedicatedProxyNames: [],
    dedicatedLaneLabel: "",
    dedicatedBlockUDP: true,
    mainSelectorGroupOverride: "",
    preferredRegionFilter: "",
    customSocketPath: "",
    enableHighRiskGuard: false,
    autoPullbackHighRiskLeaks: true,
    strictKillUnresolvedLeaks: true,
    highRiskKeywords: [...DEFAULT_HIGH_RISK_KEYWORDS],
    enableExitIPDriftCheck: false,
    expectedDedicatedExitIP: "",
    dedicatedExitProbeProxy: "",
    enableQuotaAlert: true,
    lowQuotaPercentThreshold: 15,
    lowQuotaGBThreshold: 30,
    expiryWarningDays: 7,
    enableSpikeAlert: true,
    spikeWindowSeconds: 300,
    spikeThresholdMB: 500,
    enableStaticIPExpiryAlert: false,
    staticIPCycleStartISO: "",
    staticIPCycleDays: 30,
    staticIPWarningDays: 3,
    staticIPAutoRolloverIfAlive: true,
    enableStaticIPHealthCheck: false,
    hidePillInFullScreen: true,
    quietEdgePeekingMode: false
  };
}
