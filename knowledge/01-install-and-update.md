# Install & update on Linux servers

Source: code.claude.com/docs/en/setup (fetched 2026-12-04). Binary layout and PATH behavior verified on the
a reference deployment server (Ubuntu aarch64, Claude Code 2.1.336).

## Install (native installer — recommended)

```bash
curl -fsSL https://claude.ai/install.sh | bash
```

Pick a channel/version at install time (the channel you choose becomes the auto-update default):

```bash
curl -fsSL https://claude.ai/install.sh | bash -s stable     # ~1 week behind, skips major regressions
curl -fsSL https://claude.ai/install.sh | bash -s latest     # newest immediately (default)
curl -fsSL https://claude.ai/install.sh | bash -s 2.1.336    # exact version pin
```

Re-install / switch version later without the curl pipe:

```bash
claude install stable        # or: latest, or an exact version like 2.1.336
claude install --force 2.1.336
```

### Where it lands (verified on server)

- Launcher symlink: `~/.local/bin/claude` → `~/.local/share/claude/versions/<VERSION>`
- Versions dir: `~/.local/share/claude/versions/` — the native installer keeps the running version + the two
  newest and deletes the rest on its own.

### The PATH trap (VERIFIED — this bites servers)

On a reference deployment server the **login-shell PATH did not contain `~/.local/bin`** at the moment a
non-interactive/systemd context runs, even though `~/.profile` adds it. `.profile` only runs for login shells;
systemd services, cron, and `ssh host 'cmd'` often don't get it. Observed server login PATH:

```
/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games:/snap/bin
```

**Fix:** set PATH explicitly wherever you launch claude unattended. The server's systemd unit does exactly this:

```ini
Environment=PATH=/home/appuser/.local/bin:/usr/local/bin:/usr/bin:/bin
```

Symptom if you skip it: `claude: command not found` in the service, or a `-p` run that never starts.

## Alpine / musl

`apk add bash curl` first (Alpine ships neither; installer and runtime need bash/zsh). musl targets exist:
`linux-x64-musl`, `linux-arm64-musl`.

## Updates

Native installs **auto-update in the background** (check on startup + periodically); the new version takes effect
**the next time you start Claude Code** — a long-lived process keeps running the old version until restart. This is
the root of the "update installed / restart to apply" failure (see 09-failure-modes.md).

### Channel

`autoUpdatesChannel` in settings.json: `"latest"` (default) or `"stable"`. For enterprise, enforce via managed settings.
Package-manager installs (apt/dnf/apk/brew/winget) choose channel by repo/cask, not this setting, and do **not** auto-update.

### Pin a minimum version (avoid downgrade when moving to stable)

```json
{ "autoUpdatesChannel": "stable", "minimumVersion": "2.1.336" }
```

Background updates and `claude update` refuse anything below `minimumVersion`. (`requiredMinimumVersion` /
`requiredMaximumVersion` are *managed-settings* keys that make Claude refuse to **start** outside a range.)

### Disable auto-updates

```json
{ "env": { "DISABLE_AUTOUPDATER": "1" } }
```

`DISABLE_AUTOUPDATER` only stops the background check — `claude update`/`claude install` still work. To block
every update path (for self-distributed fleets / NFS homes), set `DISABLE_UPDATES` instead.
Confirm with `claude doctor` → `Auto-updates` line.

### Manual update / rollback (VERIFIED on Ubuntu 24.04 VM)

```bash
claude update                 # apply newest now; prints "...to version <new>" or "up to date"
claude install 2.1.300        # ROLLBACK/DOWNGRADE: install an older exact version
ls ~/.local/share/claude/versions/     # see what's on disk to roll back to
```

Verified (TEST A, tests/MATRIX.md): `claude install 2.1.300` on a box running 2.1.336 **downgraded** it — the
`~/.local/bin/claude` symlink repointed to `versions/2.1.300`, `claude --version`→2.1.300, both versions kept on
disk. This is the rollback mechanism (the installer's version arg does the same at install time).

### "Update applies only on next start" — VERIFIED

Proven with real version strings (TEST A): a long-running `claude -p` process on 2.1.300 kept its binary
(`/proc/<pid>/exe` → `versions/2.1.300`) while `claude update` **immediately** moved the `~/.local/bin/claude`
symlink to `versions/2.1.336` and a fresh `claude --version` returned 2.1.336. The running process is unaffected
because it holds the old binary file open; only the next invocation picks up the new one. **To adopt an update you
must restart the process** (see 09 and 05 — restart at an idle moment with `KillSignal=SIGINT`).

### Custom launcher note

If `~/.local/bin/claude` is replaced with your own script, auto-update still installs new versions under
`versions/` but your launcher keeps running whatever it points at, and Claude keeps **every** version on disk
(can't tell which you need). `claude doctor` will say the launcher "was not created by the native installer."

## Network storage (NFS homes shared across machines)

A running session reads the binary from disk mid-run; if it's deleted/truncated the session crashes
(`Bus error` on Linux). On shared homes: install to local disk, keep each version in its own dir, delete an old
version only when no machine can still be running it, and set `DISABLE_UPDATES` + deploy versions yourself.

## Verify

```bash
claude --version      # prints e.g. "2.1.336 (Claude Code)"
claude doctor         # read-only install + settings diagnostics, no session, no trust prompt
```
