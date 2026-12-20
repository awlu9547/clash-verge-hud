#!/usr/bin/env python3
"""Repository quality gate for ClashVergeHUD:
- Validates XML well-formedness & hygiene of all SVG assets
- Verifies required bilingual/dual-theme visual assets exist
- Checks all relative file links, image/srcset paths, and #heading anchors in Markdown docs
- Verifies version consistency across scripts/build-app.sh, windows/package.json,
  windows/src-tauri/tauri.conf.json, windows/src-tauri/Cargo.toml, and CHANGELOG.md
"""
from __future__ import annotations

import json
import os
import re
import sys
import unicodedata
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

REQUIRED_ASSETS = [
    "assets/hero-dark.svg",
    "assets/hero-light.svg",
    "assets/hero-zh-dark.svg",
    "assets/hero-zh-light.svg",
    "assets/architecture-dark.svg",
    "assets/architecture-light.svg",
    "assets/architecture-zh-dark.svg",
    "assets/architecture-zh-light.svg",
    "assets/screenshots/showcase-en-dark.png",
    "assets/screenshots/showcase-en-light.png",
    "assets/screenshots/showcase-zh-dark.png",
    "assets/screenshots/showcase-zh-light.png",
    "assets/screenshots/simulator-en-dark.png",
    "assets/screenshots/simulator-en-light.png",
    "assets/screenshots/simulator-zh-dark.png",
    "assets/screenshots/simulator-zh-light.png",
    "assets/screenshots/win-showcase-en-dark.png",
    "assets/screenshots/win-showcase-en-light.png",
    "assets/screenshots/win-showcase-zh-dark.png",
    "assets/screenshots/win-showcase-zh-light.png",
    "assets/screenshots/win-simulator-en-dark.png",
    "assets/screenshots/win-simulator-en-light.png",
    "assets/screenshots/win-simulator-zh-dark.png",
    "assets/screenshots/win-simulator-zh-light.png",
]

REQUIRED_DOCS = [
    "README.md",
    "README_ZH.md",
    "LICENSE",
    "SECURITY.md",
    "CONTRIBUTING.md",
    "CHANGELOG.md",
]


def github_slug(heading: str) -> str:
    """Approximates GitHub's markdown heading anchor algorithm (ASCII + CJK)."""
    text = heading.strip()
    # Strip inline markdown formatting like `code`, **bold**, [label](url)
    text = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", text)
    text = re.sub(r"[`*_~]", "", text)
    out = []
    for ch in text.lower():
        if ch == " " or ch == "-":
            out.append("-")
        else:
            cat = unicodedata.category(ch)
            # Keep letters, numbers, CJK ideographs, underscores
            if cat[0] in ("L", "N") or ch == "_":
                out.append(ch)
    return "".join(out)


def extract_anchors(md_path: Path) -> set[str]:
    anchors: set[str] = set()
    counts: dict[str, int] = {}
    in_code_fence = False
    for line in md_path.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if stripped.startswith("```"):
            in_code_fence = not in_code_fence
            continue
        if in_code_fence:
            continue
        m = re.match(r"^#{1,6}\s+(.+?)\s*#*$", stripped)
        if m:
            base = github_slug(m.group(1))
            if base in counts:
                counts[base] += 1
                anchors.add(f"{base}-{counts[base]}")
            else:
                counts[base] = 0
                anchors.add(base)
        for id_match in re.finditer(r'\bid=["\']([^"\']+)["\']', line):
            anchors.add(id_match.group(1))
    return anchors


def strip_code_blocks(text: str) -> str:
    lines = []
    in_fence = False
    for line in text.splitlines():
        if line.strip().startswith("```"):
            in_fence = not in_fence
            continue
        if not in_fence:
            lines.append(line)
    return "\n".join(lines)


def validate_svgs(errors: list[str]) -> int:
    svg_paths = sorted(list((ROOT / "assets").glob("**/*.svg")) + list((ROOT / "Resources").glob("**/*.svg")))
    for svg in svg_paths:
        rel = svg.relative_to(ROOT)
        raw = svg.read_text(encoding="utf-8")
        try:
            root = ET.fromstring(raw)
        except ET.ParseError as exc:
            errors.append(f"[SVG XML] {rel}: parse error: {exc}")
            continue
        for elem in root.iter():
            tag = elem.tag.split("}")[-1].lower()
            if tag == "script":
                errors.append(f"[SVG Hygiene] {rel}: forbidden <script> element")
            for k, v in elem.attrib.items():
                val = v.strip().lower()
                if "javascript:" in val:
                    errors.append(f"[SVG Hygiene] {rel}: forbidden javascript: in {k}")
                if k.endswith("href") and (val.startswith("http://") or val.startswith("https://")):
                    errors.append(f"[SVG Hygiene] {rel}: external href not allowed: {v}")
    return len(svg_paths)


def validate_required_files(errors: list[str]) -> None:
    for rel in REQUIRED_ASSETS + REQUIRED_DOCS:
        p = ROOT / rel
        if not p.is_file() or p.stat().st_size == 0:
            errors.append(f"[Missing File] {rel}")


def validate_markdown(errors: list[str]) -> int:
    md_files = [ROOT / name for name in ("README.md", "README_ZH.md", "SECURITY.md", "CONTRIBUTING.md", "CHANGELOG.md")]
    anchor_cache = {p: extract_anchors(p) for p in md_files if p.is_file()}
    checked_links = 0

    link_patterns = [
        re.compile(r"!?\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)"),
        re.compile(r'\b(?:href|src|srcset)=["\']([^"\']+)["\']'),
    ]

    for md in md_files:
        if not md.is_file():
            continue
        body = strip_code_blocks(md.read_text(encoding="utf-8"))
        rel_md = md.relative_to(ROOT)
        for pat in link_patterns:
            for match in pat.finditer(body):
                target = match.group(1).strip()
                if not target or target.startswith(("http://", "https://", "mailto:", "data:")):
                    continue
                checked_links += 1
                if target.startswith("#"):
                    frag = target[1:]
                    if frag not in anchor_cache[md]:
                        errors.append(f"[Broken Anchor] {rel_md}: {target} (available: {sorted(anchor_cache[md])})")
                    continue
                if "#" in target:
                    file_part, frag = target.split("#", 1)
                else:
                    file_part, frag = target, None
                resolved = (md.parent / file_part).resolve()
                if not resolved.exists():
                    errors.append(f"[Broken Path] {rel_md}: {target}")
                    continue
                if frag is not None and resolved.suffix.lower() == ".md":
                    target_anchors = anchor_cache.get(resolved) or extract_anchors(resolved)
                    if frag not in target_anchors:
                        errors.append(f"[Broken Anchor] {rel_md}: {target}")
    return checked_links


def validate_version(errors: list[str]) -> str | None:
    build_sh = (ROOT / "scripts/build-app.sh").read_text(encoding="utf-8")
    m = re.search(r'VERSION="\$\{VERSION:-([0-9]+\.[0-9]+\.[0-9]+)\}"', build_sh)
    if not m:
        errors.append("[Version] Could not find default VERSION in scripts/build-app.sh")
        return None
    version = m.group(1)

    pkg_path = ROOT / "windows/package.json"
    if not pkg_path.is_file():
        errors.append("[Version] Missing windows/package.json")
    else:
        pkg_ver = json.loads(pkg_path.read_text(encoding="utf-8")).get("version")
        if pkg_ver != version:
            errors.append(
                f"[Version] windows/package.json version ({pkg_ver}) != scripts/build-app.sh ({version})"
            )

    tauri_path = ROOT / "windows/src-tauri/tauri.conf.json"
    if not tauri_path.is_file():
        errors.append("[Version] Missing windows/src-tauri/tauri.conf.json")
    else:
        tauri_ver = json.loads(tauri_path.read_text(encoding="utf-8")).get("version")
        if tauri_ver != version:
            errors.append(
                f"[Version] windows/src-tauri/tauri.conf.json version ({tauri_ver}) != scripts/build-app.sh ({version})"
            )

    cargo_path = ROOT / "windows/src-tauri/Cargo.toml"
    if not cargo_path.is_file():
        errors.append("[Version] Missing windows/src-tauri/Cargo.toml")
    else:
        cargo_text = cargo_path.read_text(encoding="utf-8")
        cm = re.search(r'^version\s*=\s*"([^"]+)"', cargo_text, re.MULTILINE)
        cargo_ver = cm.group(1) if cm else None
        if cargo_ver != version:
            errors.append(
                f"[Version] windows/src-tauri/Cargo.toml version ({cargo_ver}) != scripts/build-app.sh ({version})"
            )

    changelog = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    if f"## [{version}]" not in changelog:
        errors.append(f"[Version] CHANGELOG.md missing release heading '## [{version}]'")
    return version


def main() -> int:
    errors: list[str] = []
    validate_required_files(errors)
    svg_count = validate_svgs(errors)
    link_count = validate_markdown(errors)
    version = validate_version(errors)

    if errors:
        print(f"FAIL: validation found {len(errors)} issue(s):", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    print(
        f"PASS: validate.py checked {svg_count} SVGs, {len(REQUIRED_ASSETS)} visual assets, "
        f"{link_count} local doc links/anchors, and version {version}."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
