#!/usr/bin/env bash
# Read-only diagnosis: does Orca's wsl.exe start the distro as root?
# Usage: bash diagnose.sh [distro]
set -u

WSL=/mnt/c/Windows/System32/wsl.exe
[ -x "$WSL" ] || { echo "run this inside WSL (wsl.exe not found at $WSL)"; exit 1; }

DISTRO="${1:-$("$WSL" -l -q 2>/dev/null | tr -d '\r\0' | sed '/^$/d' | head -1)}"
[ -n "$DISTRO" ] || { echo "no distro found; pass one: bash diagnose.sh Ubuntu"; exit 1; }

echo "distro: $DISTRO"
echo -n "fresh wsl.exe identity: "
WSL_UTF8=1 "$WSL" -d "$DISTRO" --exec id 2>/dev/null | head -1 || echo "(failed)"
echo -n "this session identity:  "; id

WINUSER="${USERPROFILE_HINT:-$(ls /mnt/c/Users 2>/dev/null | grep -vE '^(All Users|Default|Default User|Public|desktop.ini)$' | head -1)}"
ORCA="/mnt/c/Users/$WINUSER/AppData/Roaming/Orca"
if [ -d "$ORCA" ]; then
  echo "== pinned WSL hosts ($ORCA/orca-wsl-host-deployments.json)"
  jq -r '.deployments[]? | "  \(.distro): linuxUser=\(.linuxUser // "unpinned (distro default)")"' \
    "$ORCA/orca-wsl-host-deployments.json" 2>/dev/null || echo "  (unreadable)"
  echo "== registered environments"
  jq -r '.environments[]?.id // empty' "$ORCA/orca-environments.json" 2>/dev/null | sed 's/^/  /'
else
  echo "Orca data dir not found at $ORCA (pass the Windows user via USERPROFILE_HINT)"
fi

echo "== stale root server"
if ls -d /root/.orca-remote >/dev/null 2>&1; then
  echo "  /root/.orca-remote exists (root server was deployed)"
else
  echo "  no /root/.orca-remote (needs root to confirm absence)"
fi
