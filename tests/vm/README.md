# VM-only empirical tests (TEST A & TEST B)

These two tests need a real Linux box with real systemd and the ability to trigger an actual update, so run them on
a disposable VM. The examples here assume a throwaway **Ubuntu 24.04 Lima VM** — referred to as `testvm` below,
with a service user `appuser` and home `/home/appuser` (substitute your own names), real system+user systemd and
passwordless sudo — driven from the host with `limactl shell testvm -- bash -lc '…'`. Results are folded into
`../MATRIX.md` (TEST A / TEST B sections). Pipe any token into the VM via stdin only and never write it into these
files — they are redaction-clean.

## Files
- `test-a.sh` — deferred-update / rollback test. Installs an older version, starts a long run on it, triggers
  `claude update`, and compares the running process's `/proc/PID/exe` vs the moved symlink vs a fresh `claude --version`.
- `supervisor.py` — minimal headless-session supervisor (the `../../reference-configs/supervisor-pattern.md` loop),
  used by the systemd units. Includes the two fixes the live test forced: `.running` nested under the inbox so the
  requeue path returns items to the inbox, and the `--` separator before the prompt (a prompt starting with `-` is
  otherwise parsed as a CLI flag).
- `cc-nopath.service` — unit WITHOUT `Environment=PATH`; proves the PATH trap (supervisor can't find `claude`).
- `cc-session.service` — unit WITH `Environment=PATH=/home/<user>/.local/bin:…`; the working reference pattern.
- `test-b.sh` — drives the deploy: TURN 1 store, TURN 2 resume-recall, SIGINT restart at idle, TURN 3 recall-after-restart.

## Reproduce
```bash
# in the VM, as the service user, with Claude Code installed and a token in ~/.claude/settings.json env:
bash ~/test-a.sh                     # deferred update / rollback
sudo cp cc-*.service /etc/systemd/system/ && sudo systemctl daemon-reload
bash ~/test-b.sh                     # systemd deploy, continuity, SIGINT restart
```

## Key results (see ../MATRIX.md for the full table)
- Rollback / older version = `claude install <exact-version>` (repoints the `~/.local/bin/claude` symlink).
- "Update applies only on next start": CONFIRMED — `claude update` moves the symlink immediately, but a running
  process keeps its old binary (`/proc/PID/exe`); the next invocation gets the new one.
- PATH trap: a systemd unit WITHOUT an explicit `Environment=PATH` including `~/.local/bin` cannot find `claude`
  (systemd's default PATH omits it). WITH it, the service runs.
- Token in `~/.claude/settings.json` `env` authenticates the service (no token in the unit).
- `KillSignal=SIGINT` + `systemctl restart` stops the supervisor gracefully at idle; the resumed session survives
  the restart (recalled a stored word across it).
- NEW gotcha: a headless prompt beginning with `-` is parsed as a flag — pass it after `--`.
