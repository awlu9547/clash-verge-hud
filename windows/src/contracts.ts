export type AppLanguage = "system" | "en" | "zh-Hans";

export type RouteLane = "dedicated" | "proxy" | "direct";

export type OverrideMatchType =
  | "domain"
  | "domainSuffix"
  | "ipCIDR"
  | "processPathRegex"
  | "processName";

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
