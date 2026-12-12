# Orca WSL host starts as `root` instead of your user

Fix for [stablyai/orca](https://github.com/stablyai/orca) WSL hosts that open terminals as `root`, plus the migration path from **herdr** to Orca's native WSL terminals.

Verified on Orca `1.4.308`, WSL `2.4.13.0`, Windows 11 `10.0.26100`, Ubuntu 24.04.

## TL;DR

```powershell
# 1. Windows-side truth: which user does a fresh wsl.exe start as?
wsl.exe --exec id            # uid=0(root)  ← this is the bug

# 2. Fix the distro's registered default user (no root, no restart)
wsl.exe --manage ubuntu --set-default-user wush
wsl.exe --exec id            # uid=1000(wush)

# 3. Quit Orca, then strip its pinned root host record
taskkill /IM Orca.exe
#    %APPDATA%\Orca\orca-environments.json          drop id == "wsl:ubuntu"
#    %APPDATA%\Orca\orca-wsl-host-deployments.json  drop environmentId == "wsl:ubuntu"
#    %APPDATA%\Orca\remote-runtime-e2ee-v2-hosts.json  drop the old pairing key
#    %APPDATA%\Orca\orchestration.db                DELETE FROM paired_server_announced WHERE environment_id='wsl:ubuntu';

# 4. Purge the stale root server, then re-add the distro in Orca
wsl.exe -d ubuntu -u root --exec bash /tmp/purge-root-orca.sh
```

Re-add: **Settings → Remote Orca servers → WSL hosts → Add WSL distro**.

## Symptoms

- Orca terminals on a WSL host run as `root` (`whoami` → `root`, prompt `#`).
- `sudo` is not needed for anything; files created by agents are owned by `root`.
- An interactive shell opened from Windows Terminal is the right user, so it looks like "Orca is broken", not "WSL is misconfigured".
- After changing the WSL default user, Orca can fail with:
  ```
  orcad_identity_mismatch: the server on remote port 6800 is not this host's Orca server
  ```
  and the host can neither be connected nor removed ([issue #49180](https://github.com/stablyai/orca/issues/49180)).

## Why it happens

Two independent facts combine:

1. **WSL decides the login user at `wsl.exe` launch time** from the distro registration (`DefaultUid` under `HKCU\Software\Microsoft\Windows\CurrentVersion\Lxss`), unless `/etc/wsl.conf` has `[user] default=`. A long-lived shell keeps the identity it was started with, so `whoami` inside your session proves nothing about what Windows will spawn.
2. **Orca pins the Linux account when the host is added** (`linuxUser` in `%APPDATA%\Orca\orca-wsl-host-deployments.json`) and passes it as `-u <user>` on every host `wsl.exe` call — see `src/main/wsl/orcad/wsl-orcad-host-user.ts` and [PR #49360](https://github.com/stablyai/orca/pull/49360). If the distro's default was `root` at add time, Orca records `"linuxUser":"root"` and keeps using it forever, even after you change the default.

Orca then deploys its server under that account: `/root/.orca-remote`, `/root/.orca`, daemon socket `/root/.orca/daemon/daemon-v74.sock`. Every terminal inherits it.

## Step 1 — fix the distro's default user

Requires WSL ≥ 2.0 (`wsl.exe --version`) and does **not** need Linux root or a distro restart:

```powershell
wsl.exe --manage ubuntu --set-default-user wush
wsl.exe --exec id
```

Expected: `uid=1000(wush)`.

Persistent, OS-level fallback (needs `sudo` inside the distro, takes effect on next distro start):

```ini
# /etc/wsl.conf
[user]
default=wush
```

Do not rely on `/etc/wsl.conf` alone: with no `[user]` section the registry value wins, and that is what Orca invokes.

## Step 2 — reset Orca's pinned host record

Quit Orca first — it rewrites these files.

```powershell
taskkill /IM Orca.exe
```

Back up, then edit in `%APPDATA%\Orca\` (replace `ubuntu` with your distro name):

| File | Change |
|---|---|
| `orca-environments.json` | remove the object with `"id": "wsl:ubuntu"` from `environments` |
| `orca-wsl-host-deployments.json` | remove the object with `"environmentId": "wsl:ubuntu"` from `deployments` |
| `remote-runtime-e2ee-v2-hosts.json` | remove the old pairing key from `hosts` |
| `orchestration.db` | `DELETE FROM paired_server_announced WHERE environment_id='wsl:ubuntu';` |

From WSL the JSON edits are safe with `jq` (the Windows mount ignores rename, so write through `cat`):

```bash
cd "/mnt/c/Users/$WINUSER/AppData/Roaming/Orca"
ts=$(date +%Y%m%d-%H%M%S)
for f in orca-environments.json orca-wsl-host-deployments.json remote-runtime-e2ee-v2-hosts.json; do
  cp -p "$f" "$f.bak-$ts"
done
jq '.environments |= map(select(.id != "wsl:ubuntu"))' orca-environments.json > /tmp/a && cat /tmp/a > orca-environments.json
jq '.deployments  |= map(select(.environmentId != "wsl:ubuntu"))' orca-wsl-host-deployments.json > /tmp/b && cat /tmp/b > orca-wsl-host-deployments.json
jq --arg k "$PAIRING_KEY" '.hosts |= map(select(. != $k))' remote-runtime-e2ee-v2-hosts.json > /tmp/c && cat /tmp/c > remote-runtime-e2ee-v2-hosts.json
sqlite3 orchestration.db "DELETE FROM paired_server_announced WHERE environment_id='wsl:ubuntu';"
```

Orca `1.4.308+` also exposes **Remove** in *Settings → Remote Orca servers → WSL hosts*. Use it when it works; the file surgery above is the fallback for the identity-mismatch state.

## Step 3 — purge the stale root server

The old `orcad` still runs as root and holds ports 6768/6800. You cannot kill it as your user; run a script as root through `wsl.exe` (inline `sh -c` quoting through `wsl.exe` is unreliable — use a file):

```bash
# save as /tmp/purge-root-orca.sh, then:
wsl.exe -d ubuntu -u root --exec bash /tmp/purge-root-orca.sh
```

The script is [`scripts/purge-root-orca.sh`](scripts/purge-root-orca.sh). It stops the root `orcad` supervisor, its `daemon-entry.js`, the distro holder, then removes `/root/.orca`, `/root/.orca-remote` and `/root/.cache/orca`.

> Never run `wsl --shutdown` from inside a WSL-hosted agent session: it kills the session. Kill the PIDs instead.

## Step 4 — re-add the distro

**Settings → Remote Orca servers → WSL hosts → Add WSL distro → ubuntu.**

Because the default user is now correct, Orca installs its server in `/home/<user>/.orca-remote` and records `linuxUser` as that user. New terminals, agents and file previews run as your account. The old projects re-bind to the same deterministic environment id (`wsl:ubuntu`).

## Migrating from herdr to native Orca terminals

herdr installs four overlapping surfaces; removing only the binary brings it back on the next interactive zsh.

```bash
# 1. autostart block in ~/.zshrc: "# >>> herdr autostart >>>" ... "# <<< herdr autostart <<<"
#    (plus the now-empty "# Section N: Herdr auto-attach" header)
zsh -n ~/.zshrc

# 2. Claude Code hook: .hooks.SessionStart entry running herdr-agent-state.sh
jq '.hooks.SessionStart |= map(select((.hooks // [] | map(.command // "") | join(" ") | test("herdr") | not)))' \
  ~/.claude/settings.json > /tmp/s.json && cat /tmp/s.json > ~/.claude/settings.json
jq -e . ~/.claude/settings.json >/dev/null
rm -f ~/.claude/hooks/herdr-agent-state.sh

# 3. omp extension installed by herdr
rm -f ~/.omp/agent/extensions/herdr-omp-agent-state.ts

# 4. binaries/config (back up the 37 MB config first)
mkdir -p ~/backups
tar czf ~/backups/herdr-uninstall-$(date +%Y%m%d-%H%M%S).tar.gz -C ~/.config herdr
rm -rf ~/.config/herdr ~/.local/bin/herdr ~/.cache/herdr
```

The running `herdr server` is usually the parent of your agent session, so it survives its deleted binary. Close the panes, then from a fresh WSL shell:

```bash
pkill -f "$HOME/.local/bin/herdr"
```

With the autostart block and binary gone, nothing restarts it.

## Verify

```bash
wsl.exe --exec id                                    # uid=<you>, not root
ls -d /root/.orca /root/.orca-remote                 # gone
ps -eo user,pid,args | grep '[o]rca-remote'          # gone
jq . "$APPDATA/Orca/orca-wsl-host-deployments.json"  # deployments: [] before re-add
zsh -n ~/.zshrc && jq -e . ~/.claude/settings.json   # config still valid
```

Inside Orca after re-adding: open a terminal on the WSL host, `whoami` and `echo $HOME` must be your user/home, and `ls -ld ~/.orca-remote` must be owned by you.

## Gotchas

- `whoami` in an existing terminal proves nothing; always test with a **fresh** `wsl.exe --exec id`.
- `%APPDATA%` here means the Windows account that runs Orca — from WSL it is `/mnt/c/Users/<WinUser>/AppData/Roaming/Orca`.
- Windows mounts ignore `rename(2)`: `jq > file` can truncate. Write to `/tmp` then `cat > file`.
- Keep Orca updated. The pinning behavior and the removable-host fix landed in the `1.4.27x`–`1.4.30x` range; older builds cannot drop an unreachable host.
- Orca never starts a stopped distro just to reconnect; open the host or a terminal for it.

## References

- [Orca #49180 — WSL Hosts: identity mismatch after changing default WSL user](https://github.com/stablyai/orca/issues/49180) (the JSON workaround this guide automates)
- [Orca PR #49360 — pin the host's Linux user, let Remove drop an unreachable host](https://github.com/stablyai/orca/pull/49360)
- [Orca docs — WSL Hosts](https://orca.dev/docs/wsl-hosts) · [Troubleshooting](https://orca.dev/docs/troubleshooting)
- [Microsoft Learn — WSL basic commands (`--manage`, `--set-default-user`)](https://learn.microsoft.com/en-us/windows/wsl/basic-commands)
- [Orca source — `wsl-orcad-host-user.ts`](https://github.com/stablyai/orca/blob/main/src/main/wsl/orcad/wsl-orcad-host-user.ts)
