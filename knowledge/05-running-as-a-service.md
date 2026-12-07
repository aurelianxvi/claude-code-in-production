# Running Claude Code as a service

This pattern runs Claude Code headless, resumed, unattended, with usage-limit survival and auto-restart. It is
drawn from a production headless deployment and verified end-to-end on a disposable VM. This is the pattern to copy.

> **VM-verified (TEST B, tests/MATRIX.md + tests/vm/):** this exact pattern (system unit + supervisor loop + token
> in `~/.claude/settings.json` `env`) was deployed from scratch on a disposable Ubuntu 24.04 systemd box and
> confirmed end-to-end: the PATH trap (fails without `Environment=PATH`, works with), real headless turns, `session_id`
> persistence + resume continuity, and a `KillSignal=SIGINT` `systemctl restart` that stops gracefully at idle with
> the resumed session surviving the restart. Two things the live test forced into the pattern: pass the prompt after
> a `--` separator (a prompt starting with `-` is parsed as a flag), and nest `.running` under the inbox so the
> requeue path returns items to the inbox.

## The shape that works: a supervisor loop, NOT a TUI in tmux

Run headless sessions, not an interactive TUI: the `--resume` command is what an unattended workload should use.
An interactive session under a terminal multiplexer creates far more failure modes (see 09-).

The pattern is a **systemd template service per session**, each running a small Python supervisor that calls
`claude -p --resume` in a loop over an inbox of work items. There is **no tmux and no interactive claude** in the
running path.

## The systemd unit (verified live: /etc/systemd/system/cc-session@.service)

```ini
[Unit]
Description=headless Claude Code session %i (claude -p --resume over its inbox)
After=network.target

[Service]
User=appuser
Environment=HOME=/home/appuser
Environment=PATH=/home/appuser/.local/bin:/usr/local/bin:/usr/bin:/bin   # ← ~/.local/bin MUST be explicit
Environment=SESSION_NAME=%i
WorkingDirectory=/home/appuser/%i
ExecStart=/home/appuser/myapp/.venv/bin/python /home/appuser/myapp/app/session.py %i
KillSignal=SIGINT          # SIGINT ends a turn cleanly; SIGTERM leaves it unfinished (see 04-)
TimeoutStopSec=120
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
```

Enable two seats: `systemctl enable --now cc-session@web cc-session@worker`.

Key choices and why:
- **`Restart=always` + `RestartSec=10`** — crash/OOM/limit kill → systemd brings it back; the supervisor re-queues
  any in-flight work on restart so nothing is dropped.
- **Explicit `PATH`** — login-shell PATH on this box omits `~/.local/bin` (see 01-). Without this line the service
  can't find `claude`.
- **`HOME` set explicitly** — so `~/.claude` resolves. For a per-seat box add
  `Environment=CLAUDE_CONFIG_DIR=/home/appuser/.claude/seats/NN`.
- **`KillSignal=SIGINT`** — `systemctl stop/restart` then ends the current claude turn gracefully (the supervisor
  catches `KeyboardInterrupt` and exits 0, so a stop doesn't look like a crash).
- Auth comes from `~/.claude/settings.json`'s `env` block (the OAuth token), not from the unit — keeps the token out
  of the unit file and out of `systemctl show`.

## The supervisor loop (the pattern, distilled)

```
one systemd worker per session (flock on a .lock file — never two -p runs on one session id)
on start: recover() → move any .running/ items back to the queue (crash-safe)
loop forever:
    items = take_all(inbox)              # claim every queued item atomically (rename into .running/)
    if none: sleep 3; continue
    sid = read(session_id file)          # persisted resumable id
    rc, out = run `claude -p <prompt built from items> --output-format json \
                        --permission-mode bypassPermissions --model <file> --resume <sid>`
              (own env: drop ANTHROPIC_API_KEY and any app-specific vars; set the unattended knobs from 04-)
    res = last JSON line of out
    if res.session_id: atomically write it back to the session_id file   # continuity across turns
    limit = parse usage-limit reset time from out (see 08-)
    if rc != 0 or res.is_error or not res:
        put items back (never drop); sleep until (limit_reset + 120s) or 120s; continue
    else:
        delete claimed items (done); post the final result where it belongs
```

Hard-won details worth copying (each addresses a real failure mode):

1. **Crash-safety via a `.running/` dir.** `take_all` renames queued files into `<session>/.running/`; `recover()`
   on startup moves them back. A failed run / limit stop also puts them back. Nothing is ever dropped.
2. **Persist the `session_id` to a file and write it back every turn** (atomically: tmp + rename). That file IS the
   continuity. If `res.session_id` changes, follow it.
3. **One worker per session** via `fcntl.flock(..., LOCK_EX|LOCK_NB)`; a second worker exits. (Claude Code has no
   lock; two resumes race and lose messages.)
4. **Timeout + escalating signals** around the subprocess: `SIGINT` (wait 60s) → `SIGTERM` (30s) → `SIGKILL`, with
   `start_new_session=True` and `killpg` to reap leftover MCP servers / stray shells. Prevents a hung Chrome/MCP from
   stalling forever.
5. **RUN_MAX_S cap** (2h) per turn so a single turn can't run unbounded.
6. **Load MCP servers only when needed.** Default each run with `--strict-mcp-config --mcp-config '{"mcpServers":{}}'`
   (zero servers); add the browser MCPs only when the batch explicitly asks (they cost ~4.5 GB/run). See 07-.
7. **Per-run rules go in the USER prompt every turn**, because a resumed session's system prompt is frozen until
   compaction (see 04-).
8. **Hot code reload between runs** (optional): the supervisor re-execs itself when its own source changes and still
   compiles — so an edit takes effect next turn without waiting for an idle moment or a restart.
9. **A run journal** (`session-runs.jsonl`, last 2000 lines): one line per run with ok/error/limit_reset/duration —
   a watchdog reads it to detect stuck/failing sessions.

## Multiple seats / tokens on one host

- One systemd instance per seat (`cc-session@web`, `cc-session@worker`), each with its own `WorkingDirectory`, its own
  `session_id` file, and (if different accounts) its own `CLAUDE_CONFIG_DIR` → its own OAuth token.
- Keep the output/routing rules straight (e.g. only one worker posts to a given shared channel) — that's app logic,
  not Claude Code config.

## Don't do on a live box

- Don't run the interactive TUI under tmux for an unattended workload (fragile; see 09-).
- Don't `systemctl restart` to pick up a Claude Code auto-update mid-turn without `KillSignal=SIGINT` — you'll lose
  the turn. Use `claude respawn --all` for background-agent style, or stop at an idle moment.
- Don't put the token in the unit file; put it in the seat's settings.json `env`.
