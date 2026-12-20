import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import Ajv2020 from "ajv/dist/2020.js";
import addFormats from "ajv-formats";
import { describe, expect, it } from "vitest";
import type { HUDSettings, RuleOverride } from "../src/contracts.ts";
import { DEFAULT_HIGH_RISK_KEYWORDS } from "../src/contracts.ts";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const WINDOWS_DIR = path.resolve(__dirname, "..");
const REPO_ROOT = path.resolve(WINDOWS_DIR, "..");
const SCHEMAS_DIR = path.join(REPO_ROOT, "shared", "schemas");
const FIXTURES_DIR = path.join(SCHEMAS_DIR, "fixtures");

function readJson<T = unknown>(filePath: string): T {
  return JSON.parse(fs.readFileSync(filePath, "utf8")) as T;
}

function createValidator(schemaFile: string) {
  const ajv = new Ajv2020({ strict: true, allErrors: true });
  addFormats(ajv);
  const schema = readJson<Record<string, unknown>>(path.join(SCHEMAS_DIR, schemaFile));
  return ajv.compile(schema);
}

describe("shared/schemas contracts", () => {
  it("validates settings.json v2 default and partial fixtures", () => {
    const validate = createValidator("settings.schema.json");
    const defaultSettings = readJson<HUDSettings>(
      path.join(FIXTURES_DIR, "settings-v2-default.json")
    );
    const partialSettings = readJson<Record<string, unknown>>(
      path.join(FIXTURES_DIR, "settings-v2-partial.json")
    );
    const legacySettings = readJson<Record<string, unknown>>(
      path.join(FIXTURES_DIR, "settings-legacy-v1.json")
    );

    expect(validate(defaultSettings)).toBe(true);
    expect(defaultSettings.highRiskKeywords).toEqual([...DEFAULT_HIGH_RISK_KEYWORDS]);
    expect(validate(partialSettings)).toBe(true);

    // Legacy v1 omits settingsSchemaVersion and must be rejected by strict v2 schema until migrated.
    expect(validate(legacySettings)).toBe(false);

    // Unknown fields and invalid enum values must fail validation.
    expect(
      validate({
        ...defaultSettings,
        unexpectedField: true
      })
    ).toBe(false);
    expect(
      validate({
        ...defaultSettings,
        appLanguage: "fr"
      })
    ).toBe(false);
  });

  it("validates rules.json fixture and rejects invalid entries", () => {
    const validate = createValidator("rules.schema.json");
    const rules = readJson<RuleOverride[]>(path.join(FIXTURES_DIR, "rules-sample.json"));

    expect(rules).toHaveLength(5);
    expect(validate(rules)).toBe(true);

    expect(
      validate([
        {
          ...rules[0],
          lane: "unknownLane"
        }
      ])
    ).toBe(false);

    expect(
      validate([
        {
          ...rules[0],
          id: "bad-id-without-pipe"
        }
      ])
    ).toBe(false);
  });

  it("contains complete public suffix allowlist and escalation fixtures", () => {
    const data = readJson<{
      version: number;
      publicDomainSuffixes: string[];
      watchlist: string[];
      cases: Array<{ host: string; expectedParent: string | null; reason: string }>;
    }>(path.join(SCHEMAS_DIR, "public-suffix-allowlist.json"));

    expect(data.version).toBe(1);
    expect(data.publicDomainSuffixes.length).toBeGreaterThanOrEqual(35);
    expect(data.publicDomainSuffixes).toContain("co.jp");
    expect(data.publicDomainSuffixes).toContain("com.cn");
    expect(data.publicDomainSuffixes).toContain("vercel.app");
    expect(data.cases.some((c) => c.expectedParent === "googleapis.com")).toBe(true);
    expect(data.cases.some((c) => c.host === "random.co.jp" && c.expectedParent === null)).toBe(
      true
    );
  });

  it("contains sanitized exit IP drift fixtures", () => {
    const data = readJson<{
      version: number;
      proxyEndpointCases: Array<{ raw: string; expected: unknown }>;
      normalizeIPCases: Array<{ raw: string; expected: string | null }>;
      verdictCases: Array<{ verdict: string; isDrifted: boolean }>;
    }>(path.join(FIXTURES_DIR, "exit-ip-drift-cases.json"));

    expect(data.version).toBe(1);
    expect(data.proxyEndpointCases.length).toBeGreaterThanOrEqual(6);
    expect(data.normalizeIPCases.length).toBeGreaterThanOrEqual(5);
    expect(data.verdictCases.some((c) => c.verdict === "drifted" && c.isDrifted)).toBe(true);
    expect(data.verdictCases.some((c) => c.verdict === "matched" && !c.isDrifted)).toBe(true);
  });

  it("keeps Windows package, Tauri config, Cargo manifest, and macOS build script versions aligned", () => {
    const buildSh = fs.readFileSync(path.join(REPO_ROOT, "scripts", "build-app.sh"), "utf8");
    const macVersionMatch = buildSh.match(/VERSION="\$\{VERSION:-([0-9]+\.[0-9]+\.[0-9]+)\}"/);
    expect(macVersionMatch).not.toBeNull();
    const expectedVersion = macVersionMatch![1];

    const pkg = readJson<{ version: string }>(path.join(WINDOWS_DIR, "package.json"));
    const tauriConf = readJson<{ version: string }>(
      path.join(WINDOWS_DIR, "src-tauri", "tauri.conf.json")
    );
    const cargoToml = fs.readFileSync(path.join(WINDOWS_DIR, "src-tauri", "Cargo.toml"), "utf8");
    const cargoVersionMatch = cargoToml.match(/^version\s*=\s*"([^"]+)"/m);

    expect(pkg.version).toBe(expectedVersion);
    expect(tauriConf.version).toBe(expectedVersion);
    expect(cargoVersionMatch?.[1]).toBe(expectedVersion);
  });

  it("checks Rust serde field names stay aligned with settings.schema.json", () => {
    const schema = readJson<{ properties: Record<string, unknown> }>(
      path.join(SCHEMAS_DIR, "settings.schema.json")
    );
    const rustSource = fs.readFileSync(
      path.join(WINDOWS_DIR, "src-tauri", "src", "contracts.rs"),
      "utf8"
    );

    const structMatch = rustSource.match(/pub struct HudSettings\s*\{([\s\S]*?)\n\}/);
    expect(structMatch).not.toBeNull();

    const lines = structMatch![1].split("\n");
    const rustJsonKeys: string[] = [];
    let pendingRename: string | null = null;

    for (const rawLine of lines) {
      const line = rawLine.trim();
      const renameMatch = line.match(/^#\[serde\(rename\s*=\s*"([^"]+)"\)\]$/);
      if (renameMatch) {
        pendingRename = renameMatch[1];
        continue;
      }
      const fieldMatch = line.match(/^pub\s+([a-z0-9_]+)\s*:/);
      if (fieldMatch) {
        const snake = fieldMatch[1];
        const camel = snake.replace(/_([a-z0-9])/g, (_, ch: string) => ch.toUpperCase());
        rustJsonKeys.push(pendingRename ?? camel);
        pendingRename = null;
      }
    }

    expect(rustJsonKeys.sort()).toEqual(Object.keys(schema.properties).sort());
  });

  it("verifies check-privacy.sh blocks real Windows user paths and skips build dirs", () => {
    const scriptText = fs.readFileSync(
      path.join(REPO_ROOT, "scripts", "check-privacy.sh"),
      "utf8"
    );
    const pyMatch = scriptText.match(/<<'PY'\r?\n([\s\S]*?)\r?\nPY\b/);
    expect(pyMatch).not.toBeNull();
    const pyCode = pyMatch![1];

    const pythonBin = process.platform === "win32" ? "python" : "python3";
    const winPath = (...parts: string[]) => parts.join("\\");
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "cvh-privacy-test-"));
    try {
      // Allowed placeholder usernames & skipped build folders must pass.
      fs.writeFileSync(
        path.join(tmpDir, "safe.txt"),
        `${winPath("C:", "Users", "alice", "AppData", "Roaming", "ClashVergeHUD")}\n${winPath("C:", "Users", "runner", "work", "repo")}\n`,
        "utf8"
      );
      fs.mkdirSync(path.join(tmpDir, "node_modules", "pkg"), { recursive: true });
      fs.writeFileSync(
        path.join(tmpDir, "node_modules", "pkg", "ignored.txt"),
        `${winPath("C:", "Users", "realperson", "secret.txt")}\n`,
        "utf8"
      );
      fs.mkdirSync(path.join(tmpDir, "windows", "src-tauri", "target"), { recursive: true });
      fs.writeFileSync(
        path.join(tmpDir, "windows", "src-tauri", "target", "ignored.txt"),
        `${winPath("C:", "Users", "realperson", "build.log")}\n`,
        "utf8"
      );

      const passOut = execFileSync(pythonBin, ["-c", pyCode, ""], {
        cwd: tmpDir,
        encoding: "utf8"
      });
      expect(passOut).toContain("PRIVACY CHECK PASSED");

      // A real Windows user path in a tracked source file must fail.
      fs.writeFileSync(
        path.join(tmpDir, "leak.txt"),
        `${winPath("C:", "Users", "realperson", "AppData", "Roaming", "ClashVergeHUD")}\n`,
        "utf8"
      );
      expect(() =>
        execFileSync(pythonBin, ["-c", pyCode, ""], {
          cwd: tmpDir,
          encoding: "utf8",
          stdio: "pipe"
        })
      ).toThrow();
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });
});
