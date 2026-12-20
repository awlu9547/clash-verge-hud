import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { getCurrentWindow } from "@tauri-apps/api/window";
import type {
  DisplayStage,
  HUDSettings,
  HudSnapshot,
  ProxyRegion,
  RerouteScope,
  RouteLane,
  RouteSimulationResult
} from "./contracts.ts";
import { DemoStore, parseDemoQueryString } from "./demoStore.ts";

export interface HudBridge {
  readonly isTauri: boolean;
  getSnapshot(): Promise<HudSnapshot>;
  subscribe(listener: (snap: HudSnapshot) => void): Promise<() => void>;
  setDisplayStage(stage: DisplayStage): Promise<HudSnapshot>;
  startWindowDrag(): Promise<void>;
  syncDockAnchorFromWindow(): Promise<HudSnapshot>;
  updateSettings(settings: HUDSettings): Promise<HudSnapshot>;
  setAutostartEnabled(enabled: boolean): Promise<HudSnapshot>;
  simulateRoute(query: string): Promise<RouteSimulationResult | null>;
  selectProxyNode(nodeName: string): Promise<HudSnapshot>;
  testSingleNodeDelay(nodeName: string): Promise<HudSnapshot>;
  testRegionNodeDelays(region: ProxyRegion | null): Promise<HudSnapshot>;
  switchToFastestNode(region: ProxyRegion | null): Promise<HudSnapshot>;
  applyReroute(params: {
    scope: RerouteScope;
    host: string;
    rawProcess: string;
    processPath: string;
    appName: string;
    targetLane: RouteLane;
  }): Promise<HudSnapshot>;
  applySimulatedDomainRule(host: string, targetLane: RouteLane): Promise<HudSnapshot>;
  deleteManagedOverride(id: string): Promise<HudSnapshot>;
  undoLastRuleAction(): Promise<HudSnapshot>;
  enableOneClickReroute(): Promise<HudSnapshot>;
  restoreOriginalClashScript(): Promise<HudSnapshot>;
  refreshMountStatus(): Promise<HudSnapshot>;
  refreshQuotaNow(): Promise<HudSnapshot>;
  recheckStaticIpHealth(): Promise<HudSnapshot>;
  recheckExitIp(): Promise<HudSnapshot>;
  renewStaticIpCycle(): Promise<HudSnapshot>;
  dismissToast(): Promise<HudSnapshot>;
  dismissRecentAutoHeal(): Promise<HudSnapshot>;
  launchClashVerge(): Promise<void>;
  quitApp(): Promise<void>;
}

export function isTauriRuntime(): boolean {
  return typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;
}

export function createHudBridge(searchString?: string): HudBridge {
  if (isTauriRuntime()) {
    return {
      isTauri: true,
      getSnapshot: () => invoke<HudSnapshot>("get_hud_snapshot"),
      subscribe: async (listener) => {
        const unlisten = await listen<HudSnapshot>("hud-snapshot", (ev) => {
          listener(ev.payload);
        });
        return unlisten;
      },
      setDisplayStage: (stage) => invoke<HudSnapshot>("set_display_stage", { stage }),
      startWindowDrag: async () => {
        await getCurrentWindow().startDragging();
      },
      syncDockAnchorFromWindow: () => invoke<HudSnapshot>("sync_dock_anchor_from_window"),
      updateSettings: (settings) => invoke<HudSnapshot>("update_settings", { settings }),
      setAutostartEnabled: (enabled) => invoke<HudSnapshot>("set_autostart_enabled", { enabled }),
      simulateRoute: (query) => invoke<RouteSimulationResult | null>("simulate_route_query", { query }),
      selectProxyNode: (nodeName) => invoke<HudSnapshot>("select_proxy_node", { nodeName }),
      testSingleNodeDelay: (nodeName) => invoke<HudSnapshot>("test_single_node_delay", { nodeName }),
      testRegionNodeDelays: (region) => invoke<HudSnapshot>("test_region_node_delays", { region }),
      switchToFastestNode: (region) => invoke<HudSnapshot>("switch_to_fastest_node", { region }),
      applyReroute: (params) =>
        invoke<HudSnapshot>("apply_reroute", {
          scope: params.scope,
          host: params.host,
          rawProcess: params.rawProcess,
          processPath: params.processPath,
          appName: params.appName,
          targetLane: params.targetLane
        }),
      applySimulatedDomainRule: (host, targetLane) =>
        invoke<HudSnapshot>("apply_simulated_domain_rule", { host, targetLane }),
      deleteManagedOverride: (id) => invoke<HudSnapshot>("delete_managed_override", { id }),
      undoLastRuleAction: () => invoke<HudSnapshot>("undo_last_rule_action"),
      enableOneClickReroute: () => invoke<HudSnapshot>("enable_one_click_reroute"),
      restoreOriginalClashScript: () => invoke<HudSnapshot>("restore_original_clash_script"),
      refreshMountStatus: () => invoke<HudSnapshot>("refresh_mount_status"),
      refreshQuotaNow: () => invoke<HudSnapshot>("refresh_quota_now"),
      recheckStaticIpHealth: () => invoke<HudSnapshot>("recheck_static_ip_health"),
      recheckExitIp: () => invoke<HudSnapshot>("recheck_exit_ip"),
      renewStaticIpCycle: () => invoke<HudSnapshot>("renew_static_ip_cycle"),
      dismissToast: () => invoke<HudSnapshot>("dismiss_toast"),
      dismissRecentAutoHeal: () => invoke<HudSnapshot>("dismiss_recent_auto_heal"),
      launchClashVerge: () => invoke<void>("launch_clash_verge"),
      quitApp: () => invoke<void>("quit_app")
    };
  }

  const demo = new DemoStore(
    parseDemoQueryString(
      searchString ?? (typeof window !== "undefined" ? window.location.search : "")
    )
  );
  return {
    isTauri: false,
    getSnapshot: async () => demo.getSnapshot(),
    subscribe: async (listener) => demo.subscribe(listener),
    setDisplayStage: async (stage) => demo.setStage(stage),
    startWindowDrag: async () => {},
    syncDockAnchorFromWindow: async () => demo.getSnapshot(),
    updateSettings: async (settings) => demo.updateSettings(settings),
    setAutostartEnabled: async (enabled) => demo.setAutostartEnabled(enabled),
    simulateRoute: async (query) => demo.simulateRoute(query),
    selectProxyNode: async (nodeName) => demo.selectProxyNode(nodeName),
    testSingleNodeDelay: async (nodeName) => demo.testSingleNodeDelay(nodeName),
    testRegionNodeDelays: async (region) => demo.testRegionNodeDelays(region),
    switchToFastestNode: async (region) => demo.switchToFastestNode(region),
    applyReroute: async (p) => demo.applyReroute(p.scope, p.host, p.rawProcess, p.appName, p.targetLane),
    applySimulatedDomainRule: async (host, targetLane) =>
      demo.applyReroute("domain", host, "", host, targetLane),
    deleteManagedOverride: async (id) => demo.deleteManagedOverride(id),
    undoLastRuleAction: async () => demo.undoLastRuleAction(),
    enableOneClickReroute: async () => demo.getSnapshot(),
    restoreOriginalClashScript: async () => demo.getSnapshot(),
    refreshMountStatus: async () => demo.getSnapshot(),
    refreshQuotaNow: async () => demo.refreshQuotaNow(),
    recheckStaticIpHealth: async () => demo.recheckStaticIpHealth(),
    recheckExitIp: async () => demo.recheckExitIp(),
    renewStaticIpCycle: async () => demo.renewStaticIpCycle(),
    dismissToast: async () => demo.dismissToast(),
    dismissRecentAutoHeal: async () => demo.dismissRecentAutoHeal(),
    launchClashVerge: async () => {},
    quitApp: async () => {
      demo.setStage("pill");
    }
  };
}
