# The login-shell PATH requirement for the claude binary

## The problem (verified on a reference deployment, 2026-12-04)

The native installer puts the launcher at `~/.local/bin/claude` (a symlink into `~/.local/share/claude/versions/`).
`~/.local/bin` is added to PATH by `~/.profile` — but **`~/.profile` only runs for login shells.** These contexts
do NOT get it:

- systemd services
- cron jobs
- `ssh host 'command'` (non-interactive, non-login)
- many CI runners

Observed on the server, the PATH seen by such a context:

```
/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games:/snap/bin
```

No `~/.local/bin`. Result: `claude: command not found`, or exit code 127, or a service that never starts.

## Fixes (pick the one for your launch context)

### systemd (what the live unit does)
```ini
[Service]
Environment=PATH=/home/appuser/.local/bin:/usr/local/bin:/usr/bin:/bin
```

### A wrapper script / cron
Call the binary by absolute path, or set PATH first:
```bash
#!/usr/bin/env bash
export PATH="$HOME/.local/bin:$PATH"
exec claude "$@"
# or simply:  exec "$HOME/.local/bin/claude" "$@"
```

### ssh one-liners (for read-only admin, like this project's inspections)
```bash
ssh appuser@host '~/.local/bin/claude --version'      # absolute path, don't rely on PATH
```

### Make it available to login shells too (optional, doesn't help systemd/cron)
`~/.profile` already has it on Ubuntu:
```sh
if [ -d "$HOME/.local/bin" ] ; then PATH="$HOME/.local/bin:$PATH" ; fi
```
`~/.bashrc` on the server also sources `~/.local/bin/env`. Neither helps non-login/service contexts — set PATH where
the service actually launches.

## Verify
```bash
# as the service would see it:
sudo systemctl show -p Environment cc-session@web.service
# or a quick non-login probe:
ssh appuser@host 'env -i HOME=$HOME bash -lc "command -v claude || echo MISSING"'
```
