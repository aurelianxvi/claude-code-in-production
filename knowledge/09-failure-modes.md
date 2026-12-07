# Failure modes — cause → fix → prevention

Each of these is a real-world failure mode or a verified behavior. Fixes are production-tested unless marked
otherwise.

## 1. tmux TUI fragility

**Cause.** Running the interactive TUI under tmux for an unattended workload. The TUI is a full-screen terminal app;
it depends on a live pty, terminal size, and a human to answer prompts. Detached/resized/reconnected tmux panes,
writer-lock contention, and the renderer make it brittle for machine use. (A background watcher can even steal a
live TUI's writer lock via a headless pty — the same class of problem.)

**Fix.** Don't use the TUI for automation. Use `claude -p --resume` driven by a supervisor (05-). A well-designed
headless deployment has no tmux in its running path at all — an interactive session creates all sorts of problems
for automation.

**Prevention.** Service = systemd + supervisor loop + headless print mode. If a human needs to peek, read the run
journal / `systemctl status` / `journalctl`, don't attach to a TUI the service depends on.

## 2. Interactive prompts / popups swallowing input

**Cause.** A tool call that needs a human — a permission prompt, a trust dialog, `AskUserQuestion`, an MCP
elicitation — in a context with no human. In a TUI this hangs forever. Even in `-p`, a run with a *permission host*
(SDK `canUseTool` / `--permission-prompt-tool`) will **wait** on that host.

**Fix (verified).** In `-p`:
- A plain `-p` run **denies** (doesn't hang on) anything that would prompt when nothing can answer — test 3b: a gated
  `touch` was denied and the run finished. The trust dialog is skipped in `-p`.
- Make it explicit for unattended jobs: `--permission-prompts none` (denies + removes human-only tools like
  `AskUserQuestion`, cancels MCP elicitations — test 3c), or `--permission-mode bypassPermissions` for trusted boxes.
- Add `AskUserQuestion` to `permissions.deny` (a good hardening step) so the model won't even attempt it.
- `skipDangerousModePermissionPrompt: true` suppresses the bypass-mode confirmation at start.

**Prevention.** Design prompts so Claude never *needs* to ask (give it everything up front in the prompt/CLAUDE.md).
Never run a service through a permission host that can't auto-answer. Redirect stdin `< /dev/null` so it can't block
waiting for stream input either (test 1: otherwise a 3s stdin wait + warning).

## 3. Usage-limit stalls

**Cause.** The account hits its weekly/usage limit mid-run. The `-p` run returns an error result (not a crash);
naive code either treats it as success (losing the work) or spins retrying immediately (burning nothing useful).

**Fix (verified live).** Parse the reset time from the output (regex in 08-), **re-queue the work items**, sleep
until `reset + ~120s`, retry. Or rotate to another account's token/seat and retry now. A robust supervisor, on
`rc!=0 / is_error`, calls `put_back(items)` then `sleep(limit_reset + 120 - now)`.

**Prevention.** Token pool sized to throughput (02-); a watchdog over the run journal that alerts on repeated
`limit_reset`; never drop items on failure.

## 4. "Update installed / restart to apply"

**Cause.** Native installs auto-update in the background, but the new version only takes effect **on next start**. A
long-lived supervisor keeps running the old binary indefinitely. Worse, an in-place npm update on shared/NFS storage
can delete the binary a running session is reading → `Bus error` crash (01-).

**Fix.**
- To adopt an update: restart the service at an idle moment (`systemctl restart` with `KillSignal=SIGINT` so the
  current turn ends cleanly), or for background-agent style use `claude respawn --all`.
- Pin for stability: `autoUpdatesChannel: "stable"` + `minimumVersion: "<current>"` to avoid surprise version moves
  and downgrades (01-).
- On shared/NFS homes: `DISABLE_UPDATES` + deploy versions yourself, keep each version in its own dir.

**Prevention.** Decide a channel deliberately (`stable` for a production box, pin `minimumVersion`). Don't
`systemctl restart` mid-turn without SIGINT. Check `claude doctor` → auto-update line after config changes.

## 5. Stray ANTHROPIC_API_KEY hijacks the OAuth token (VERIFIED)

**Cause.** An API key outranks `CLAUDE_CODE_OAUTH_TOKEN` and is *always* used in `-p` when present. A leftover (even
bogus) `ANTHROPIC_API_KEY` in the env → `401 authentication_error`, exit 1 (test 5), despite a valid OAuth token.

**Fix / Prevention.** Scrub `ANTHROPIC_API_KEY` (and `ANTHROPIC_AUTH_TOKEN` unless using a gateway) from the service
env. A good supervisor drops it explicitly from the child environment, e.g. `DROP_ENV = ("ANTHROPIC_API_KEY",)`.

## 6. Two resumes racing on one session id

**Cause.** Two `claude -p --resume <same-id>` at once — Claude Code has no internal lock; messages are lost.

**Fix / Prevention.** One worker per session, enforced by an `flock` on a lock file (a good supervisor does this;
the second worker exits). `--fork-session` if you deliberately want a branch.

## 7. Hung MCP server / browser stalls the whole run

**Cause.** A wedged MCP server (e.g. headless Chrome) with no timeout blocks the turn; leftover child processes
survive the turn. (A hung headless Chrome can stall a run for hours if nothing bounds it.)

**Fix / Prevention.** Wrap the subprocess with a hard timeout and escalating signals (SIGINT→SIGTERM→SIGKILL) plus
`start_new_session=True`/`killpg` to reap the whole process group; start runs with zero MCP servers and opt in only
when needed (07-); raise `BASH_*_TIMEOUT_MS` deliberately, not infinitely; a stall watchdog over the run journal.

## 8. Silent settings drop in `-p` json mode (VERIFIED — mismatch M1)

**Cause.** A `-p` run shows no error dialog; a broken `settings.json` (malformed JSON, or a wrong value *type* on a
known top-level key) is dropped — **the entire file**, including your `env` token and `deny` rules. With
`--output-format text` stderr prints a "These settings did not load" notice; with **`--output-format json` the drop
is totally silent** (exit 0, `is_error:false`, 0 bytes stderr — test SX3b). An unknown key is tolerated, but a type
error is not, and it takes the whole file with it (test SX3).

**Fix / Prevention.** After every settings edit on a server run `claude doctor` (reads settings without a trust
prompt) to see what was dropped. Keep the `$schema` line so your editor flags a type error before deploy. Treat
"auth is suddenly wrong" or "my deny rule stopped working" as a probable silent settings drop. Consider a
startup self-check that asserts `claude auth status` is logged-in before trusting a run.

## 9. apiKeyHelper bad-key stall (VERIFIED — mismatch M2)

**Cause.** An `apiKeyHelper` that returns an *invalid* key (expired/rotated vault secret) does not fail fast — the
`-p` run loops on `authentication_failed` retries indefinitely (8+ retries, still going at 170 s; test A5) instead
of exiting.

**Fix / Prevention.** Wrap every unattended run in a hard wall-clock timeout + stall watchdog (a robust supervisor
caps each turn and escalates signals). Monitor `system/api_retry` events in stream-json and abort
on repeated `authentication_failed`. Validate the helper's key out-of-band before relying on it.

## 10. Prompt beginning with `-` parsed as a CLI flag (VERIFIED — mismatch M5)

**Cause.** A `claude -p` prompt whose text starts with `-` (e.g. a supervisor that formats work items as a bullet
list `- item`, or a prompt that opens with `--something`) is parsed by the CLI as an option:
`error: unknown option '- …'`, exit 1, empty stdout. Found live in the VM systemd deploy — every turn crashed with
no result until fixed.

**Fix / Prevention.** Always pass the prompt as a positional after a `--` separator:
`claude -p <flags> -- "<prompt>"` (flags before `--`, prompt after). Or guarantee the prompt never starts with `-`.
The reference supervisor (reference-configs/supervisor-pattern.md) now appends `["--", prompt]`.

## 11. systemd PATH trap (VERIFIED)

**Cause.** A systemd unit's default PATH does not include `~/.local/bin`, so the supervisor's `claude` subprocess
fails with `No such file or directory: 'claude'` and every turn is requeued, never run. Confirmed on Ubuntu 24.04:
the unit WITHOUT `Environment=PATH` could not find `claude`; WITH
`Environment=PATH=/home/<user>/.local/bin:/usr/local/bin:/usr/bin:/bin` it ran. The native installer itself warns at
install time that `~/.local/bin` is not on PATH.

**Fix / Prevention.** Set `Environment=PATH=…/.local/bin:…` explicitly in every unit (and `Environment=HOME=…` so
`~/.claude` resolves). See 01 and reference-configs/cc-session@.service.
