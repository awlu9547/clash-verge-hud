import type {
  AppLanguage,
  HandleAlertMode,
  HudSnapshot,
  OverrideMatchType,
  ProxyRegion,
  QuotaInfo,
  RouteLane
} from "./contracts.ts";

export function isChineseLanguage(lang: AppLanguage, systemLocale?: string): boolean {
  if (lang === "zh-Hans") return true;
  if (lang === "en") return false;
  const loc = (
    systemLocale ??
    (typeof navigator !== "undefined" ? navigator.language : "en")
  ).toLowerCase();
  return loc.startsWith("zh");
}

export function t(isZh: boolean, en: string, zh: string): string {
  return isZh ? zh : en;
}

export function isCriticalAlert(mode: HandleAlertMode): boolean {
  return (
    mode === "leakRed" ||
    mode === "ipDriftRed" ||
    mode === "guardDegradedRed" ||
    mode === "staticDownRed"
  );
}

export function quotaRemainingBytes(quota: QuotaInfo): number {
  const used = Math.max(0, quota.uploadBytes) + Math.max(0, quota.downloadBytes);
  return Math.max(0, quota.totalBytes - used);
}

export function quotaRemainingRatio(quota: QuotaInfo): number {
  if (quota.totalBytes <= 0) return 0;
  return Math.min(1, Math.max(0, quotaRemainingBytes(quota) / quota.totalBytes));
}

export function quotaRemainingGB(quota: QuotaInfo): number {
  return quotaRemainingBytes(quota) / 1_073_741_824;
}

export function quotaTotalGB(quota: QuotaInfo): number {
  return quota.totalBytes / 1_073_741_824;
}

export function formatShortQuota(quota: QuotaInfo, isConnected: boolean): string {
  if (quota.totalBytes > 0) {
    const gb = quotaRemainingGB(quota);
    if (gb >= 100) return `${Math.round(gb)}G`;
    return `${gb.toFixed(1)}G`;
  }
  return isConnected ? "HUD" : "OFF";
}

export function formatBytes(bytes: number): string {
  const safe = Math.max(0, bytes);
  if (safe < 1024) return `${Math.round(safe)} B`;
  const kb = safe / 1024;
  if (kb < 1024) return `${kb.toFixed(kb >= 100 ? 0 : 1)} KB`;
  const mb = kb / 1024;
  if (mb < 1024) return `${mb.toFixed(mb >= 100 ? 0 : 1)} MB`;
  const gb = mb / 1024;
  return `${gb.toFixed(2)} GB`;
}

export function formatSpeed(bps: number): string {
  const safe = Math.max(0, bps);
  if (safe < 1024) return `${Math.round(safe)} B/s`;
  const kb = safe / 1024;
  if (kb < 1024) return `${kb.toFixed(kb >= 100 ? 0 : 1)} K/s`;
  const mb = kb / 1024;
  return `${mb.toFixed(mb >= 10 ? 1 : 2)} M/s`;
}

export function formatDateISO(epochSec: number): string {
  const d = new Date(epochSec * 1000);
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, "0");
  const day = String(d.getDate()).padStart(2, "0");
  return `${y}-${m}-${day}`;
}

export function formatRelativeSync(epochSec: number, isZh: boolean, nowMs = Date.now()): string {
  const mins = Math.max(0, Math.floor((nowMs / 1000 - epochSec) / 60));
  if (mins === 0) return t(isZh, "Just synced", "刚刚对账");
  if (mins < 60) return t(isZh, `${mins}m ago`, `${mins}分前对账`);
  const hrs = Math.floor(mins / 60);
  return t(isZh, `${hrs}h ago`, `${hrs}小时前对账`);
}

export function regionBadge(region: ProxyRegion): string {
  const map: Record<ProxyRegion, string> = {
    JP: "🇯🇵",
    HK: "🇭🇰",
    SG: "🇸🇬",
    US: "🇺🇸",
    TW: "🇹🇼",
    KR: "🇰🇷",
    UK: "🇬🇧",
    DE: "🇩🇪"
  };
  return map[region];
}

export function regionName(region: ProxyRegion, isZh: boolean): string {
  const en: Record<ProxyRegion, string> = {
    JP: "Japan",
    HK: "Hong Kong",
    SG: "Singapore",
    US: "USA",
    TW: "Taiwan",
    KR: "Korea",
    UK: "UK",
    DE: "Germany"
  };
  const zh: Record<ProxyRegion, string> = {
    JP: "日本",
    HK: "香港",
    SG: "新加坡",
    US: "美国",
    TW: "台湾",
    KR: "韩国",
    UK: "英国",
    DE: "德国"
  };
  return isZh ? zh[region] : en[region];
}

export function matchTypeBadge(matchType: OverrideMatchType, isZh: boolean): string {
  switch (matchType) {
    case "domain":
      return t(isZh, "Domain", "精确域名");
    case "domainSuffix":
      return t(isZh, "Suffix", "域名后缀");
    case "ipCIDR":
      return t(isZh, "IP CIDR", "IP 段");
    case "processName":
      return t(isZh, "Process", "进程名");
    case "processPathRegex":
      return t(isZh, "App Path", "程序路径");
  }
}

export function laneDisplayName(snap: HudSnapshot, lane: RouteLane, isZh: boolean): string {
  switch (lane) {
    case "dedicated": {
      const custom = snap.settings.dedicatedLaneLabel.trim();
      if (custom) return custom;
      return t(isZh, "Dedicated", "专属出口");
    }
    case "proxy": {
      const p = snap.proxyLaneShortName.trim();
      if (p && p.toLowerCase() !== "proxy") return p;
      return t(isZh, "Proxy", "代理");
    }
    case "direct":
      return t(isZh, "Direct", "直连");
  }
}

export function localizedTag(tag: string, isZh: boolean): string {
  if (!isZh) return tag;
  const map: Record<string, string> = {
    "HUD Rule": "HUD 规则",
    "Rule Set": "规则集",
    Domain: "域名规则",
    GeoIP: "GeoIP",
    Fallback: "兜底",
    Leak: "走偏",
    Spike: "暴增"
  };
  return map[tag] ?? tag;
}

export function activeQuotaWarningText(snap: HudSnapshot, isZh: boolean): string | null {
  const q = snap.quotaGuardStatus;
  if (q.isLowQuota) {
    const gb = quotaRemainingGB(snap.quota).toFixed(1);
    const pct = Math.round(quotaRemainingRatio(snap.quota) * 100);
    return t(isZh, `Low quota · ${gb} GB (${pct}%) left`, `余量预警 · 仅剩 ${gb} GB (${pct}%)`);
  }
  if (q.isExpiringSoon && q.daysUntilExpiry !== null) {
    return t(
      isZh,
      `Plan expires in ${q.daysUntilExpiry}d`,
      `套餐仅剩 ${q.daysUntilExpiry} 天到期`
    );
  }
  if (q.staticIpStatus) {
    const st = q.staticIpStatus;
    const dedName = laneDisplayName(snap, "dedicated", isZh);
    if (st.isExpired) {
      return t(isZh, `${dedName} cycle expired (${st.endDateShortText})`, `${dedName}已到期 (${st.endDateShortText}) · 请续费`);
    }
    if (st.isWarningSoon) {
      return t(
        isZh,
        `${dedName} renews in ${st.daysRemaining}d (${st.endDateShortText})`,
        `${dedName}剩 ${st.daysRemaining} 天到期 (${st.endDateShortText})`
      );
    }
  }
  return null;
}

export function pillAlertLabel(mode: HandleAlertMode, isZh: boolean): string | null {
  switch (mode) {
    case "leakRed":
      return t(isZh, "Leak", "走偏");
    case "ipDriftRed":
      return t(isZh, "IP Drift", "IP漂移");
    case "guardDegradedRed":
      return t(isZh, "Guard Off", "防护断");
    case "staticDownRed":
      return t(isZh, "Down", "静态断");
    case "quotaAmber":
    case "none":
      return null;
  }
}
