import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import type { HandleAlertMode } from "../src/contracts.ts";
import { DemoStore, extractQueryableHost, parseDemoQueryString } from "../src/demoStore.ts";
import {
  formatBytes,
  formatShortQuota,
  formatSpeed,
  isChineseLanguage,
  pillAlertLabel
} from "../src/i18n.ts";
import { createInitialUiState, esc, renderEdgePillHtml, renderHudHtml } from "../src/ui.ts";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const WINDOWS_DIR = path.resolve(__dirname, "..");
const SRC_DIR = path.join(WINDOWS_DIR, "src");
const TAURI_DIR = path.join(WINDOWS_DIR, "src-tauri");

describe("Stage 3: --demo options, bilingual i18n, and formatting", () => {
  it("parses --demo query flags for all stages, languages, modes, and alerts", () => {
    const parsed = parseDemoQueryString(
      "?demo=1&lang=zh&stage=sim&mode=2lane&appearance=light&pinned=1&alert=ipDriftRed"
    );
    expect(parsed.enabled).toBe(true);
    expect(parsed.language).toBe("zh-Hans");
    expect(parsed.initialStage).toBe("sim");
    expect(parsed.threeLaneMode).toBe(false);
    expect(parsed.appearance).toBe("light");
    expect(parsed.pinned).toBe(true);
    expect(parsed.alertOverride).toBe("ipDriftRed");

    const defaults = parseDemoQueryString("");
    expect(defaults.language).toBe("en");
    expect(defaults.initialStage).toBe("drawer");
    expect(defaults.threeLaneMode).toBe(true);
    expect(defaults.appearance).toBe("dark");
  });

  it("resolves system, English, and Simplified Chinese languages without restart", () => {
    expect(isChineseLanguage("en", "zh-CN")).toBe(false);
    expect(isChineseLanguage("zh-Hans", "en-US")).toBe(true);
    expect(isChineseLanguage("system", "zh-CN")).toBe(true);
    expect(isChineseLanguage("system", "en-US")).toBe(false);
  });

  it("formats bytes, speeds, and compact Edge Pill quota labels accurately", () => {
    expect(formatBytes(512)).toBe("512 B");
    expect(formatBytes(15 * 1024 * 1024)).toBe("15.0 MB");
    expect(formatSpeed(2_640_000)).toBe("2.52 M/s");
    expect(
      formatShortQuota(
        {
          profileName: "Cloud",
          activeNode: "Tokyo",
          uploadBytes: 0,
          downloadBytes: 0,
          totalBytes: 250 * 1_073_741_824,
          expireTimestamp: null,
          lastSyncTimestamp: null,
          syncSourceLabel: "Verified"
        },
        true
      )
    ).toBe("250G");
  });

  it("provides concise non-overflow labels for all 5 Edge Pill alert states in EN & ZH", () => {
    const cases: Array<[HandleAlertMode, string | null, string | null]> = [
      ["leakRed", "Leak", "走偏"],
      ["ipDriftRed", "IP Drift", "IP漂移"],
      ["guardDegradedRed", "Guard Off", "防护断"],
      ["staticDownRed", "Down", "静态断"],
      ["quotaAmber", null, null],
      ["none", null, null]
    ];
    for (const [mode, enExpected, zhExpected] of cases) {
      expect(pillAlertLabel(mode, false)).toBe(enExpected);
      expect(pillAlertLabel(mode, true)).toBe(zhExpected);
      if (enExpected) expect(enExpected.length).toBeLessThanOrEqual(10);
      if (zhExpected) expect(zhExpected.length).toBeLessThanOrEqual(4);
    }
  });
});

describe("Stage 3: Interactive DemoStore & Route Simulator parity", () => {
  it("extracts valid domains/IPs and ignores plain app names", () => {
    expect(extractQueryableHost("https://API.Perplexity.ai:443/v1?q=1")).toBe("api.perplexity.ai");
    expect(extractQueryableHost("203.0.113.10")).toBe("203.0.113.10");
    expect(extractQueryableHost("Chrome")).toBeNull();
    expect(extractQueryableHost("api.")).toBeNull();
  });

  it("simulates unconnected domains, loopback, TUN exclude, and live preset/undo", () => {
    const store = new DemoStore(parseDemoQueryString("?demo=1&lang=zh&stage=sim&mode=3lane"));

    const sim = store.simulateRoute("api.perplexity.ai");
    expect(sim).not.toBeNull();
    expect(sim?.predictedLane).toBe("proxy");
    expect(sim?.canPresetRule).toBe(true);

    const loopback = store.simulateRoute("127.0.0.1");
    expect(loopback?.predictedLane).toBe("direct");
    expect(loopback?.canPresetRule).toBe(false);

    const tunExcl = store.simulateRoute("192.168.1.5");
    expect(tunExcl?.predictedLane).toBe("direct");
    expect(tunExcl?.canPresetRule).toBe(false);

    // Preset rule to dedicated and verify simulator immediately reflects top rule
    const afterPreset = store.applyReroute(
      "domain",
      "api.perplexity.ai",
      "",
      "api.perplexity.ai",
      "dedicated"
    );
    expect(afterPreset.canUndo).toBe(true);
    expect(afterPreset.managedOverrides.some((r) => r.value === "api.perplexity.ai")).toBe(true);
    expect(store.simulateRoute("api.perplexity.ai")?.predictedLane).toBe("dedicated");

    // Undo restores previous override list
    const afterUndo = store.undoLastRuleAction();
    expect(afterUndo.canUndo).toBe(false);
    expect(afterUndo.managedOverrides.some((r) => r.value === "api.perplexity.ai")).toBe(false);
  });

  it("supports node switching, fastest node selection, and live bilingual switch", () => {
    const store = new DemoStore(parseDemoQueryString("?demo=1&lang=en&stage=nodes"));
    const fastest = store.switchToFastestNode(null);
    expect(fastest.quota.activeNode).toBe("Hong Kong-01");

    const nextSettings = { ...fastest.settings, appLanguage: "zh-Hans" as const };
    const zhSnap = store.updateSettings(nextSettings);
    expect(zhSnap.settings.appLanguage).toBe("zh-Hans");
  });
});

describe("Stage 3: 3-state UI rendering (Pill / Peek / Drawer) & XSS escaping", () => {
  it("renders all 5 Edge Pill alert modes plus normal state cleanly in EN & ZH", () => {
    const modes: HandleAlertMode[] = [
      "none",
      "quotaAmber",
      "leakRed",
      "ipDriftRed",
      "guardDegradedRed",
      "staticDownRed"
    ];
    for (const mode of modes) {
      const store = new DemoStore(parseDemoQueryString(`?demo=1&stage=pill&alert=${mode}`));
      const snap = store.getSnapshot();
      const htmlEn = renderEdgePillHtml(snap, false);
      const htmlZh = renderEdgePillHtml(snap, true);
      expect(htmlEn).toContain('class="stage-pill');
      expect(htmlZh).toContain('class="stage-pill');
      if (mode === "leakRed") {
        expect(htmlEn).toContain("Leak");
        expect(htmlZh).toContain("走偏");
      } else if (mode === "ipDriftRed") {
        expect(htmlEn).toContain("IP Drift");
        expect(htmlZh).toContain("IP漂移");
      } else if (mode === "guardDegradedRed") {
        expect(htmlEn).toContain("Guard Off");
        expect(htmlZh).toContain("防护断");
      } else if (mode === "staticDownRed") {
        expect(htmlEn).toContain("Down");
        expect(htmlZh).toContain("静态断");
      }
    }
  });

  it("renders Peek Card and all 3 Drawer Tabs (Live, Rules, Settings) with Simulator & Node Picker", () => {
    // Peek Card
    const peekStore = new DemoStore(parseDemoQueryString("?demo=1&lang=zh&stage=peek"));
    const peekSnap = peekStore.getSnapshot();
    const peekHtml = renderHudHtml(peekSnap, createInitialUiState(peekSnap));
    expect(peekHtml).toContain("stage-peek");
    expect(peekHtml).toContain("切最快");
    expect(peekHtml).toContain("退出");

    // Drawer Live + Simulator + Node Picker
    const simStore = new DemoStore(parseDemoQueryString("?demo=1&lang=zh&stage=sim"));
    const simSnap = simStore.getSnapshot();
    const simUi = createInitialUiState(simSnap);
    simUi.simulation = simStore.simulateRoute(simUi.searchText);
    simUi.isNodePickerExpanded = true;
    const liveHtml = renderHudHtml(simSnap, simUi);
    expect(liveHtml).toContain("stage-drawer");
    expect(liveHtml).toContain("未连接域名试算");
    expect(liveHtml).toContain("api.perplexity.ai");
    expect(liveHtml).toContain("node-picker-card");

    // Rules Tab
    simUi.selectedTab = 1;
    const rulesHtml = renderHudHtml(simSnap, simUi);
    expect(rulesHtml).toContain("本工具置顶规则");
    expect(rulesHtml).toContain("127.0.0.1:17899");

    // Settings Tab
    simUi.selectedTab = 2;
    const settingsHtml = renderHudHtml(simSnap, simUi);
    expect(settingsHtml).toContain("开机自动启动");
    expect(settingsHtml).toContain("全屏应用时自动隐藏胶囊");
    expect(settingsHtml).toContain("简体中文");
  });

  it("escapes HTML special characters in untrusted host/app strings", () => {
    expect(esc(`<script>alert("x")</script>`)).toBe("&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt;");
  });
});

describe("Stage 3: Tauri IPC command alignment & privacy guardrails", () => {
  it("registers every frontend invoke() command in src-tauri/src/lib.rs", () => {
    const bridgeSrc = fs.readFileSync(path.join(SRC_DIR, "bridge.ts"), "utf8");
    const libSrc = fs.readFileSync(path.join(TAURI_DIR, "src", "lib.rs"), "utf8");

    const invoked = Array.from(bridgeSrc.matchAll(/invoke(?:<[^>]+>)?\(\s*"([a-z0-9_]+)"/g)).map(
      (m) => m[1]
    );
    expect(invoked.length).toBeGreaterThanOrEqual(20);

    const handlerMatch = libSrc.match(/tauri::generate_handler!\[([\s\S]*?)\]/);
    expect(handlerMatch).not.toBeNull();
    const registered = handlerMatch![1]
      .split(",")
      .map((s) => s.trim())
      .filter(Boolean);

    for (const cmd of invoked) {
      expect(registered).toContain(cmd);
    }
  });

  it("configures Win11/Win10 DWM, SHQueryUserNotificationState, tray, autostart, hotkey, and toast plugins", () => {
    const cargo = fs.readFileSync(path.join(TAURI_DIR, "Cargo.toml"), "utf8");
    expect(cargo).toContain('features = ["tray-icon"]');
    expect(cargo).toContain("tauri-plugin-autostart");
    expect(cargo).toContain("tauri-plugin-global-shortcut");
    expect(cargo).toContain("tauri-plugin-notification");
    expect(cargo).toContain("Win32_Graphics_Dwm");
    expect(cargo).toContain("Win32_UI_Shell");

    const caps = JSON.parse(
      fs.readFileSync(path.join(TAURI_DIR, "capabilities", "default.json"), "utf8")
    ) as { permissions: string[] };
    expect(caps.permissions).toContain("autostart:default");
    expect(caps.permissions).toContain("notification:default");
    expect(caps.permissions).toContain("global-shortcut:default");
    expect(caps.permissions).toContain("core:window:allow-start-dragging");
  });

  it("never exposes subscription_url or controller secret in HudSnapshot DTO", () => {
    const hudStateSrc = fs.readFileSync(path.join(TAURI_DIR, "src", "hud_state.rs"), "utf8");
    const structMatch = hudStateSrc.match(/pub struct HudSnapshot\s*\{([\s\S]*?)\n\}/);
    expect(structMatch).not.toBeNull();
    const body = structMatch![1];
    expect(body).not.toMatch(/\bsubscription_url\b/);
    expect(body).not.toMatch(/\bsecret\b/);
    expect(body).toContain("has_subscription_url");
  });
});
