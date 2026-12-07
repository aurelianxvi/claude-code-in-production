# Headless / non-interactive & resume

Source: code.claude.com/docs/en/headless + cli-reference (fetched 2026-12-04). JSON shape, resume continuity, exit
codes, stdin-wait all VERIFIED on a local workstation (2.1.336) — see tests/.

## The core invocation

```bash
claude -p "<prompt>" \
  --output-format json \
  --permission-mode bypassPermissions \
  --model claude-opus-5-5 \
  --resume <session-id> \
  < /dev/null
```

- `-p` / `--print`: run non-interactively and exit. No TUI, no trust dialog (skipped in `-p`).
- `< /dev/null`: **important.** Without it a `-p` run waits ~3s for stdin before proceeding and prints
  `Warning: no stdin data received in 3s…` (VERIFIED, test 1). Always redirect stdin from `/dev/null` (or pipe real
  input) in a service, so it never blocks waiting for a stream that will never close.

## --output-format

- `text` (default): plain text result to stdout.
- `json`: one result object (parse the last `{...}` line / the whole stdout).
- `stream-json`: newline-delimited events (needs `--verbose`; add `--include-partial-messages` for token deltas).

### JSON result fields (VERIFIED — actual 2.1.336 output)

Captured from a real run (test 1). Fields a supervisor cares about:

| Field | Meaning |
| :- | :- |
| `session_id` | The id to pass to `--resume` next turn. **Persist this.** |
| `result` | The final assistant text. |
| `is_error` | `true` on failure (auth error, etc.). |
| `subtype` | `"success"` etc. |
| `terminal_reason` | `"completed"`, `"api_error"`, … |
| `num_turns` | agentic turns used. |
| `total_cost_usd`, `modelUsage` | client-side cost estimate (per model). |
| `permission_denials` | array of tool calls that were denied (empty when none). |
| `api_error_status`, `api_error_type` | e.g. `401`, `"authentication_error"` on auth failure. |
| `type` | `"result"` — find the result message by this. |

A new (`system/init`) stream event (stream-json) carries `mcp_servers`, `plugins`, `plugin_errors`,
`mcp_server_errors` — use these in CI to fail when a plugin or MCP server didn't load.

## Exit codes (VERIFIED where noted)

- `0` success (test 1).
- non-zero on failure; `1` on an auth/API error with `is_error:true` (test 5: bogus key → exit 1, `api_error_status:401`).
- `124` if your own wrapper's timeout fires (our test harness; not a claude code).
- `143` if the process is stopped with **SIGTERM** — the in-progress turn is left unfinished with no recorded result.
- `127` = `command not found` (PATH problem; see 01-).

To end a turn cleanly, send **SIGINT**, not SIGTERM. On SIGTERM Claude kills running Bash process trees, runs
`SessionEnd` hooks, then exits. The a reference deployment unit uses `KillSignal=SIGINT` + `TimeoutStopSec=120` for exactly
this reason.

## Resume / continuity (VERIFIED)

A resumed headless run gives interactive-like continuity: the conversation and its context carry over.

```bash
# turn 1 — capture the id
sid=$(claude -p "Start the task" --output-format json < /dev/null | jq -r '.session_id')
# turn 2 — same conversation, remembers everything
claude -p "Continue from where you left off" --resume "$sid" --output-format json < /dev/null
```

Test 2: taught the word PLATYPUS in turn 1, asked for it in turn 2 via `--resume <sid>` → returned `PLATYPUS`,
same `session_id`. Confirmed.

- `--continue` / `-c`: resume the most recent conversation in the cwd. `claude -p --continue` includes `-p`/SDK/`/loop`
  sessions (plain `--continue` skips them).
- `--resume <id|name|path>`: resume a specific session; can also take the absolute path to the `.jsonl` transcript.
  By ID it searches the current project then every project on the machine.
- `--fork-session`: resume but get a NEW session id (branch the conversation).
- `--session-id <uuid>`: force a specific id for a fresh conversation (you choose the id up front).
- `--no-session-persistence`: don't save to disk (can't resume) — opposite of what a server wants.

**Single-writer rule:** two `-p` runs on the same session id concurrently lose messages — Claude Code has no lock
of its own. The a reference deployment supervisor enforces one worker per session with an `flock` on a `.lock` file. Do the
same if you resume one conversation from a loop.

### System prompt on a resumed conversation (gotcha)

The system prompt is rendered once on the conversation's FIRST request and **reused verbatim on every later request
and resume** until the conversation is compacted (`--system-prompt-snapshot on`, the default). So changing
`--append-system-prompt` text between resumed turns has NO effect until compaction. The a reference deployment supervisor
works around this by **putting its per-run rules in the user prompt** (the batch header) every turn, not only in the
appended system prompt. If you need fresh prompt text each turn, pass `--system-prompt-snapshot off`.

## --bare (fast scripted calls)

Skips hooks, skills, MCP auto-discovery, auto-memory, CLAUDE.md. Faster startup. BUT: does not read OAuth token /
keychain (use `ANTHROPIC_API_KEY`/`apiKeyHelper`), doesn't run project hooks/MCP, no background tasks. Good for
one-shot linters; wrong for the subscription-OAuth server sessions. Will become the default for `-p` in a future release.

## Useful unattended knobs (env)

- `CLAUDE_CODE_RESUME_INTERRUPTED_TURN=1` — on resume, continue the turn that SIGTERM/crash interrupted.
- `BASH_DEFAULT_TIMEOUT_MS` / `BASH_MAX_TIMEOUT_MS` — raise Bash command timeouts for long jobs.
- `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS` — cap (ms) a `-p` run waits for background work after the turn (default 10 min; `0` = no cap).
- `CLAUDE_CODE_DISABLE_BACKGROUND_TASKS=1` — turn off background commands/subagents for predictable one-turn runs.

(The a reference deployment supervisor sets all four.)

## Piped input

`cat file | claude -p "…"` works; stdin is capped at 10MB (over → clean error, non-zero). For big inputs, write a
file and reference its path in the prompt.
