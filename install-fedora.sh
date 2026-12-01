#!/bin/bash
# One-click installer for OMS-fingerprint-linux on Fedora (x86_64).
#
# Can be run directly from a cloned repo, or remotely via:
#   curl -fsSL https://raw.githubusercontent.com/zyp556678/OMS-fingerprint-linux/main/install-fedora.sh | bash
set -euo pipefail

REPO_SLUG="zyp556678/OMS-fingerprint-linux"
FORCE_REMOTE=0

while [ $# -gt 0 ]; do
    case "$1" in
        --remote) FORCE_REMOTE=1; shift ;;
        -h|--help)
            echo "Usage: $0 [--remote]"
            exit 0
            ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

run_root() {
    if [ "$(id -u)" -eq 0 ]; then
        "$@"
    elif [ -t 0 ] && command -v sudo >/dev/null 2>&1; then
        sudo "$@"
    elif command -v pkexec >/dev/null 2>&1 && { [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; }; then
        pkexec "$@"
    elif command -v sudo >/dev/null 2>&1; then
        sudo "$@"
    else
        echo "Error: need root privileges (sudo or pkexec)." >&2
        exit 1
    fi
}

TMP_DIR=""
cleanup() {
    if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
        rm -rf "$TMP_DIR"
    fi
}
trap cleanup EXIT

RPM_PATH=""
SCRIPT_PATH="${BASH_SOURCE[0]:-}"
if [ "$FORCE_REMOTE" -eq 0 ] && [ -n "$SCRIPT_PATH" ] && [ -f "$SCRIPT_PATH" ]; then
    SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"
    for cand in "$SCRIPT_DIR"/dist/libfprint-2-omsmoc-[0-9]*.x86_64.rpm; do
        if [ -f "$cand" ]; then
            RPM_PATH="$cand"
        fi
    done
fi

if [ -z "$RPM_PATH" ]; then
    TMP_DIR="$(mktemp -d)"
    echo "==> Fetching latest release metadata from GitHub ($REPO_SLUG)"
    JSON_PATH="$TMP_DIR/release.json"
    curl -fsSL "https://api.github.com/repos/$REPO_SLUG/releases/latest" -o "$JSON_PATH"
    ASSET_URL="$(python3 - "$JSON_PATH" <<'PY'
import json, re, sys
with open(sys.argv[1], encoding="utf-8") as f:
    data = json.load(f)
for asset in data.get("assets", []):
    name = asset.get("name", "")
    if re.match(r"^libfprint-2-omsmoc-[0-9].*\.x86_64\.rpm$", name):
        print(asset["browser_download_url"])
        print(name)
        break
PY
)"
    DL_URL="$(printf '%s\n' "$ASSET_URL" | sed -n '1p')"
    DL_NAME="$(printf '%s\n' "$ASSET_URL" | sed -n '2p')"
    if [ -z "$DL_URL" ] || [ -z "$DL_NAME" ]; then
        echo "Error: could not find .x86_64.rpm asset in latest GitHub release." >&2
        exit 1
    fi
    RPM_PATH="$TMP_DIR/$DL_NAME"
    echo "==> Downloading $DL_NAME"
    curl -fL --progress-bar "$DL_URL" -o "$RPM_PATH"
fi

echo "==> Installing $RPM_PATH"
run_root dnf install -y "$RPM_PATH"

echo
echo "==> Verifying fingerprint service"
if command -v fprintd-list >/dev/null 2>&1; then
    fprintd-list "${USER:-$(id -un)}" || true
fi
echo
echo "Done. Launch 'oms-fprint-manager' (or find 'OMS 指纹管理器' in the app menu) to enroll or map fingerprints."
