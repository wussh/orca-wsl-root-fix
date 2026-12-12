#!/usr/bin/env bash
# Stop the stale root-owned Orca server inside a WSL distro and delete its files.
#
# Run it as root THROUGH wsl.exe, either way works:
#   wsl.exe -d <distro> -u root --exec bash purge-root-orca.sh
#   sudo bash purge-root-orca.sh
#
# Why a script file instead of `wsl.exe ... --exec sh -c '...'`: wsl.exe's
# argument parsing mangles nested quotes, so inline scripts silently no-op.
set -u

echo "== before"
ps -eo user,pid,args | grep '[o]rca-remote' || echo "  no orca-remote processes"

# Supervisor first, then its daemon, then the distro holder that keeps the host alive.
pkill -f '/root/.orca-remote/orcad-' 2>/dev/null
pkill -f 'daemon-entry.js' 2>/dev/null
pkill -f 'wsl-holder-release' 2>/dev/null
sleep 2
# Anything that respawned, then anything left.
pkill -9 -f '/root/.orca-remote/' 2>/dev/null
sleep 1

rm -rf /root/.orca /root/.orca-remote /root/.cache/orca

echo "== after"
ls -d /root/.orca* 2>/dev/null || echo "  root Orca dirs removed"
ps -eo user,pid,args | grep '[o]rca-remote' || echo "  root Orca processes gone"
