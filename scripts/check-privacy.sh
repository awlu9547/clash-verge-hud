#!/usr/bin/env bash
# Generic privacy & hygiene gate for open-source releases:
# Fails if tracked text files contain local macOS/Windows user paths, non-RFC5737/non-RFC1918
# public IPv4s, subscription tokens/secrets, or non-public bundle identifiers.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

CHECK_HISTORY_REF=""
for arg in "$@"; do
  case "$arg" in
    --check-history=*) CHECK_HISTORY_REF="${arg#*=}" ;;
    *)
      echo "Usage: $0 [--check-history=<git-ref>]" >&2
      exit 1
      ;;
  esac
done

if command -v python3 >/dev/null 2>&1 && python3 -c "import sys" >/dev/null 2>&1; then
  PYTHON_BIN="python3"
elif command -v python >/dev/null 2>&1 && python -c "import sys" >/dev/null 2>&1; then
  PYTHON_BIN="python"
else
  echo "ERROR: Python 3 is required to run scripts/check-privacy.sh" >&2
  exit 1
fi

"$PYTHON_BIN" - "$CHECK_HISTORY_REF" <<'PY'
import ipaddress
import os
import re
import subprocess
import sys

root_dir = os.getcwd()
history_ref = sys.argv[1]

BLOCKED_PATTERNS = [
    ("local-macos-user-path", re.compile(r"/Users/(?!<|your|alice|bob|user|runner|example)[A-Za-z0-9._-]+/")),
    (
        "local-windows-user-path",
        re.compile(
            r"[A-Za-z]:(?:\\+|/)Users(?:\\+|/)(?!<|(?:your|alice|bob|user|runner|example)(?:\\+|/))[A-Za-z0-9._-]+(?:\\+|/)",
            re.I,
        ),
    ),
    ("private-local-bundle-id", re.compile(r"\blocal\.[a-z0-9_-]+\.clashverge", re.I)),
    ("subscription-token-url", re.compile(r"https?://(?!sub\.example\.com)[^\s\"']+?(?:token|secret|password|key)=[A-Za-z0-9_-]{8,}", re.I)),
    ("private-key-block", re.compile(r"-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----")),
]

IPV4_RE = re.compile(r"\b(\d{1,3}(?:\.\d{1,3}){3})\b")

ALLOWED_PUBLIC_IPS = {
    "1.1.1.1",
    "1.0.0.1",
    "8.8.8.8",
    "8.8.4.4",
    "9.9.9.9",
}

ALLOWED_AUTHOR_EMAILS = {
    "luanwen06@gmail.com",
    "148851232+awlu9547@users.noreply.github.com",
}

def is_safe_ipv4(ip_str: str) -> bool:
    try:
        ip = ipaddress.IPv4Address(ip_str)
    except ValueError:
        return True
    if ip_str in ALLOWED_PUBLIC_IPS:
        return True
    safe_nets = [
        ipaddress.IPv4Network("0.0.0.0/8"),
        ipaddress.IPv4Network("10.0.0.0/8"),
        ipaddress.IPv4Network("100.64.0.0/10"),
        ipaddress.IPv4Network("127.0.0.0/8"),
        ipaddress.IPv4Network("169.254.0.0/16"),
        ipaddress.IPv4Network("172.16.0.0/12"),
        ipaddress.IPv4Network("192.0.2.0/24"),
        ipaddress.IPv4Network("192.168.0.0/16"),
        ipaddress.IPv4Network("198.51.100.0/24"),
        ipaddress.IPv4Network("203.0.113.0/24"),
        ipaddress.IPv4Network("224.0.0.0/4"),
        ipaddress.IPv4Network("240.0.0.0/4"),
    ]
    return any(ip in net for net in safe_nets)

SKIP_DIRS = {".git", ".build", ".swiftpm", "dist", "node_modules", "target"}
SKIP_REL_PREFIXES = ("windows/src-tauri/target/", "src-tauri/target/")
SKIP_EXTS = {
    ".png", ".jpg", ".jpeg", ".icns", ".ico",
    ".zip", ".dmg", ".exe", ".msi", ".dll", ".pdb",
    ".gif", ".webp",
}

violations = []

for dirpath, dirnames, filenames in os.walk(root_dir):
    dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
    for fn in filenames:
        full = os.path.join(dirpath, fn)
        rel = os.path.relpath(full, root_dir).replace("\\", "/")
        if rel == "scripts/check-privacy.sh" or rel.startswith(SKIP_REL_PREFIXES):
            continue
        if os.path.splitext(fn)[1].lower() in SKIP_EXTS:
            continue
        try:
            with open(full, "r", encoding="utf-8", errors="ignore") as f:
                lines = f.readlines()
        except OSError:
            continue

        for lineno, line in enumerate(lines, 1):
            for label, pat in BLOCKED_PATTERNS:
                if pat.search(line):
                    violations.append(f"{rel}:{lineno}: [{label}] {line.strip()[:120]}")
            for m in IPV4_RE.finditer(line):
                ip = m.group(1)
                if not is_safe_ipv4(ip):
                    violations.append(f"{rel}:{lineno}: [public-ipv4:{ip}] {line.strip()[:120]}")

if history_ref:
    log_out = subprocess.check_output(
        ["git", "log", history_ref, "--format=%h|%ae|%ce|%s"],
        cwd=root_dir,
        text=True,
    )
    for line in log_out.splitlines():
        parts = line.split("|", 3)
        if len(parts) < 4:
            continue
        sha, ae, ce, subject = parts
        if ae.lower() not in ALLOWED_AUTHOR_EMAILS:
            violations.append(f"git-log({history_ref}:{sha}): [unexpected-author-email] {ae}")
        if ce.lower() not in ALLOWED_AUTHOR_EMAILS:
            violations.append(f"git-log({history_ref}:{sha}): [unexpected-committer-email] {ce}")
        for label, pat in BLOCKED_PATTERNS:
            if pat.search(subject):
                violations.append(f"git-log({history_ref}:{sha}): [{label}] {subject}")

if violations:
    print("PRIVACY CHECK FAILED:")
    for v in violations:
        print("  -", v)
    sys.exit(1)

print("PRIVACY CHECK PASSED (0 violations).")
PY
