# Claude Code Mastery — knowledge index

Goal: configure and run Claude Code on Linux servers flawlessly — headless, unattended, multi-account,
surviving usage limits and restarts, never wedged on an interactive prompt.

All facts here are from the official docs (code.claude.com, fetched 2026-12-04) AND/OR verified by hands-on
test on a local workstation (Claude Code 2.1.336) or read-only inspection of a reference server. Anything
not confirmed is marked `[UNVERIFIED]`.

> **Empirical test matrix:** [../tests/MATRIX.md](../tests/MATRIX.md) is the authoritative hands-on verification —
> one row per real `claude` invocation, doc-claim vs OBSERVED, with mismatches surfaced first. Reproduce with
> `tests/test-*.sh`. The four places reality diverged from the docs (read these):
> - **M1** — a broken settings.json is dropped **silently** under `--output-format json` (exit 0, empty stderr); the "stderr lists what didn't load" notice appears only with `text` output. A silent loss of your token `env` + deny rules.
> - **M2** — an `apiKeyHelper` that returns a *bad* key **retries forever** (doesn't fail fast) → headless stall.
> - **M3** — one wrong-typed top-level key drops the **entire** settings file, not just that key.
> - **M4** — `permission_denials` only lists tool calls the model actually *attempted*; gate on outcomes, not this array.
> - **M5** — a headless prompt that begins with `-` (e.g. a bullet list) is parsed as a CLI flag and the run exits 1; pass the prompt after a `--` separator.
>
> TEST A (deferred update / rollback) and TEST B (clean systemd deploy: PATH trap, token-from-settings auth, resume
> continuity, SIGINT graceful restart, session survival) were run empirically on a disposable Ubuntu 24.04 VM — see
> the TEST A / TEST B sections of the matrix.

| File | One-line summary |
| :- | :- |
| [01-install-and-update.md](01-install-and-update.md) | Native installer, version pinning, `autoUpdatesChannel`, rollback, where the binary lives, the login-shell PATH trap. |
| [02-authentication-and-tokens.md](02-authentication-and-tokens.md) | Auth precedence (verbatim), `CLAUDE_CODE_OAUTH_TOKEN` vs `ANTHROPIC_API_KEY`, `claude setup-token`, multi-account pools, token rotation on usage limits. |
| [03-settings-json.md](03-settings-json.md) | Full settings schema, file locations + precedence, `env`-vs-shell precedence, per-seat `CLAUDE_CONFIG_DIR`, which keys don't apply from where. |
| [04-headless-and-resume.md](04-headless-and-resume.md) | `claude -p`, `--output-format json` fields, exit codes, `--resume`/`--continue` continuity, the stdin-wait trap, `--bare`. |
| [05-running-as-a-service.md](05-running-as-a-service.md) | systemd unit pattern, HOME/PATH/CLAUDE_CONFIG_DIR in units, the supervisor-loop pattern that a reference deployment actually uses, single-writer rule. |
| [06-permissions-and-safety.md](06-permissions-and-safety.md) | Permission modes, what `-p` starts in, denying `AskUserQuestion`, `--permission-prompts none`, `bypassPermissions` gotchas on a server. |
| [07-mcp-plugins-hooks.md](07-mcp-plugins-hooks.md) | MCP config on a server, loading zero/explicit MCP servers in `-p`, plugins (`enabledPlugins`), hooks that don't run in `-p`. |
| [08-model-selection-and-limits.md](08-model-selection-and-limits.md) | Model aliases, `opus[1m]` 1M context, full-id pinning, fallback chains, usage-limit behavior and the reset-time parse. |
| [09-failure-modes.md](09-failure-modes.md) | The failures we actually hit: tmux TUI fragility, interactive prompts swallowing input, usage-limit stalls, update-needs-restart, long-turn message queueing. Cause → fix → prevention. |
| [10-context-and-compaction.md](10-context-and-compaction.md) | **What the model actually sees each turn:** bounded working context, NOT the full transcript. Auto-compaction mechanism (`compact_boundary`/`compactMetadata`, 238k→15k verified), interactive-vs-headless = cache/lifecycle not compaction, `--autocompact`/`--system-prompt-snapshot` controls. Corrects the transcript-size error. |
| [11-server-execution-modes.md](11-server-execution-modes.md) | `--bg` background sessions, `claude agents/attach/logs/stop/rm/respawn`, the hidden `claude daemon` supervisor, `--cloud`, self-hosted `--environment`, remote-control — and why `-p --resume` under systemd beats them all for unattended servers. *(draft: doc/help-sourced; sharp items verified in MATRIX + tests/ctx evidence)* |
| [12-headless-io-surface.md](12-headless-io-surface.md) | Full `-p` I/O: the captured `result`/stream-json schema (gate on `is_error`+`api_error_status`, not `subtype`), `rate_limit_event`/`resetsAt`, exit codes (1 is overloaded), SIGINT-not-SIGTERM, `--json-schema`/`--max-budget-usd`/`--fallback-model`/`--permission-prompts`. *(draft: capture/doc-sourced)* |
| [13-config-agents-extensibility.md](13-config-agents-extensibility.md) | `--agents`/subagents (same account limits), `claude mcp`, the 34 hook events + `-p` status, isolation modes (`--bare`/`--safe-mode`/`--restricted`) precise effects, `--setting-sources`, `doctor`/`purge`/`import`/`auto-mode`. *(draft: doc/help-sourced; `--bare` OAuth drop verified in MATRIX)* |
| [14-flag-matrix.md](14-flag-matrix.md) | **Consolidated verified CLI flag & subcommand matrix** (2.1.337): tool-gating (`--tools`/`--disallowedTools`/`permissions.allow`/`deny`), settings+MCP scoping (`--setting-sources`/`--strict-mcp-config`/`.mcp.json`), session identity (`--session-id`/`--no-session-persistence`/`--fork-session`), system-prompt flags, `--bare` auth refusal, and turnless subcommands incl. the **`auto` mode AI classifier**. Status-tagged ✅/📄/⛔. |

**Draft status (2026-12-04):** Files 11–13 were built from the official docs + `--help` + captured outputs by research agents and are tagged per claim (`[DOC]`/`[HELP]`/`[CAPTURED]`/`[UNKNOWN]`). Treat `[DOC]`/`[UNKNOWN]` claims as not-yet-empirically-verified. The **verified-this-session** findings are in `tests/MATRIX.md` (M7, M8) and `tests/ctx/*findings.md`. Empirical verification pass of 11–13's open items is ongoing.

## Rotation implementations

- [Linux/headless supervisor](../reference-configs/supervisor-pattern.md): structured quota events, explicit
  per-seat settings on each fresh process, shared resume history and bounded cooldowns.
- [Local interactive supervisor](../reference-configs/local-rotation/): macOS launchd/tmux + Telegram reference,
  sanitized code/configuration, deployment notes and credential-free process tests. This is a separate mode,
  not an endorsement of interactive tmux for unattended Linux server jobs.

## The one-paragraph answer (if you read nothing else)

Run Claude Code on a server as `claude -p --resume <session-id> --output-format json --permission-mode bypassPermissions`
driven by a **supervisor process** (systemd service running a small loop), never an interactive TUI in tmux. Authenticate
with `CLAUDE_CODE_OAUTH_TOKEN` (from `claude setup-token`) placed in `~/.claude/settings.json`'s `env` block, and **strip
`ANTHROPIC_API_KEY` from the environment** (a present API key — even a bogus one — outranks the OAuth token and 401s the run:
verified). Keep the resumable `session_id` on disk so each turn continues the same conversation. On a usage-limit stop, the
run exits non-zero; parse the reset time from the output, sleep until then, and retry the same items — don't drop them. Never
rely on interactive tools: a headless run denies anything that would prompt (verified), so it won't hang, but you must design
so Claude never *needs* `AskUserQuestion`. Put `~/.local/bin` on the unit's PATH explicitly — the login shell does not.
