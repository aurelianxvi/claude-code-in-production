# Roadmap — complete, reproducibly-verified coverage

Goal: cover the Claude Code surface **completely**, with every claim reproducibly verified against a real install,
and re-verified every release. This project makes no standing claims — the work product stands on its own. This
file tracks the gap between what has been proven and complete coverage.

## Status legend
🟢 verified by test (version noted) · 🟡 doc/help-sourced draft, not yet tested · 🔴 untested / unknown · ⬜ not started

## 1. Operational / headless surface (already covered) — keep current

| Area | Status | Notes |
| :- | :- | :- |
| Auth precedence, OAuth-vs-API-key, token-in-env | 🟢 | 02; verified 2.1.337 |
| Multi-seat `CLAUDE_CONFIG_DIR` pools, rotation on limit | 🟢 | 02; org-scoped cache verified |
| settings.json precedence + silent-drop bugs (M1/M3) | 🟢 | 03; verified |
| Managed settings = org-delivered (Team console) | 🟢 | 03; console-verified |
| Headless `-p`, `--resume`/`--continue`, exit codes, stdin trap | 🟢 | 04; verified |
| systemd service / supervisor pattern | 🟢 | 05; VM TEST B |
| Usage-limit wire format + reset parse (M6) | 🟢 | 08; verified twice, real notices |
| Prompt-cache topology (graded ~1h, org-scoped) | 🟢 | 10; battery t06/t05/t06b |
| Idle/auto compaction behavior | 🟢 | 10; small-session null + 238k→15k auto |
| `--bare` logs out OAuth (M8); apiKeyHelper stall (M2) | 🟢 | 02/13; verified |

## 2. Doc-sourced drafts to promote to tested (the near-term work)

Files 11–13 were built by research agents from docs + `--help` + captured output. Each open claim must be
reproduced on a real install or cut.

| Item | Status | Verification task |
| :- | :- | :- |
| Execution modes: `--bg`, `agents/attach/logs/stop/rm`, `daemon`, `--cloud`, `--environment` | 🟡→🟢 (bg) | 11 — **`--bg` lifecycle DONE (t11)**: gates + start/list/logs/rm. **`daemon` + `respawn` DONE (t18)**: on-demand transient daemon (status pid/version/uptime/origin; state per-`CLAUDE_CONFIG_DIR`; sockets /tmp/cc-daemon-<uid>/<hash>/), `respawn`→restarted on current binary, `daemon stop --any`→clean. Remaining: `attach` (interactive, opens in terminal — low server value), `--cloud`, `--environment` (blocked). |
| Full `-p` I/O surface: stream-json schema, `--json-schema`, `--max-budget-usd`, `--fallback-model`, `--permission-prompts` | 🟢 | DONE (t16): `--json-schema`→`structured_output`+`result`, bad schema exit 1; `--max-budget-usd`→first turn runs then `error_max_budget_usd` exit 1 w/ overshoot (post-turn backstop); `--include-partial-messages`→`stream_event` lines; `--fallback-model` accepted (trigger UNVERIFIED); `--permission-prompts none` only gates prompt-layer ops; **headless `default` mode is risk-aware** (echo runs, touch/rm/Write denied). Remaining: `--fallback-model` live trigger, `--input-format stream-json` round-trip. |
| Subagents `--agents`: account/limit sharing, isolation | 🟢 | DONE (t12): per-subagent `model` honored (haiku subagent under sonnet parent) ⇒ routes to a different model's limit; spawn tool=`Agent`; surfacing + on-disk subagent transcript path characterized. **`isolation:worktree` DONE (t19)**: creates a real git worktree at `<repo>/.claude/worktrees/agent-<id>/` on branch `worktree-agent-<id>`; subagent writes isolated there, main tree untouched; persists when changed. Remaining: concurrent-subagent limit draw. |
| The 35 hook events + which fire under `-p` | 🟢 | DONE (t02b+t02c): enum is **35** (binary-extracted), all accepted with no warning. **12/35 confirmed firing** headless — 8 baseline + SubagentStart/SubagentStop (subagent) + PostToolUseFailure (tool fail) + PreCompact (/compact). Honest negatives logged (FileChanged not on Write; PreSkillShellCommand not on a Bash-using skill; PostCompact not on /compact). Remaining conditional triggers: model-switch, permission-prompt path, worktree, teammate/task/elicitation. |
| Isolation modes `--bare`/`--safe-mode`/`--restricted` exact effects | 🟢 | 13 — `--bare`: OAuth drop (M8) + skill-list (t13). **`--safe-mode` + `--restricted` DONE (t17):** restricted forces default mode, refuses bypass (exit 1), drops Bash/WebFetch, surfaces Glob/Grep, ignores settings files (token via env only); safe-mode disables user customizations (custom skill + auto-memory) but keeps built-ins; **`--tools` is a whole-set allowlist in all modes, not additive**. Remaining: bare `/name` invocation (needs API key). |

## 3. Untested surface (the breadth gap)

| Area | Status | First test |
| :- | :- | :- |
| MCP servers under `-p` (load/zero/explicit, failure behavior) | 🟢 | DONE (t08): zero/healthy/broken all characterized; correct CI gate = `mcp_servers[].status`. **`MCP_TIMEOUT` DONE (t20)**: ms-bounded `initialize` handshake; slow server → `status:failed` under a short timeout, `connected` under a long one, run never fails. **HTTP transport DONE (t21)**: `type:http` streamable-HTTP server → connected, tool callable, same gate as stdio. Remaining: OAuth-gated HTTP server, background-task survival. |
| Plugins (`enabledPlugins`, marketplace, load order) | 🟢 | DONE (t10): 6 built-ins always load; `--plugin-dir` registers local plugin+skill; corrupt-vs-missing manifest behavior + CI gate characterized. Remaining: `enabledPlugins`+marketplace install path, load order, plugin hooks/MCP under `-p`. |
| Hooks firing matrix (interactive vs `-p`, blocking vs async) | 🔴 | see §2 |
| Skills (invocation, precedence, `-p` availability) | 🟢 | DONE (t09): invocable headless via model-discovery (Skill tool_use) AND `/name` prompt (inline expand). Remaining: project-vs-user precedence; `--bare` `/name` resolution; `disableSkillShellExecution`. |
| Claude Agent SDK (building agents, parity with CLI) | 🟢 | DONE (t14+t15): Python SDK 0.2.190 wraps the installed CLI; `query()` works headless with OAuth (no API key); same typed event model; SDK types confirm the 35-hook enum. **t15:** in-process MCP tools (`@tool`/`create_sdk_mcp_server`) invoked end-to-end; `ClaudeSDKClient` multi-turn carries context; **`can_use_tool` fires only on tools that need approval** (MCP/unlisted) — NOT built-ins in headless default mode (which auto-allow); `PreToolUse` hook is the reliable headless gate; SDK `hooks=` accepts only 10/35 events; settings bypass mode shadows `can_use_tool`. Remaining: external stdio/HTTP MCP via SDK, `fork_session`/session-store APIs, `AgentDefinition` subagents via SDK. |
| Full flag/setting matrix (every `--flag`, every settings key) | 🟢 | **Consolidated in `knowledge/14-flag-matrix.md`.** Tool-gating closed (t22/t23: `--tools` allowlist, `--disallowedTools` hard-block even under bypass, `permissions.allow`/`deny`). Settings/MCP scoping (t24/t25: `--setting-sources` gates user/project/local independently, default loads all three; `--strict-mcp-config`; `.mcp.json` is the headless project MCP location). Session identity (t26: `--session-id`/`--no-session-persistence`/`--fork-session`). System prompt (t27: `--system-prompt` replaces, `--append-system-prompt` adds). `--bare` OAuth refusal (t28). Turnless subcommands + **auto-mode classifier** fully mapped (t29). Remaining: a few 📄 stream-plumbing flags and the `--cloud`/IDE flags (env-blocked). |
| Cross-version drift (behavior change per release) | 🟢 | DONE (mechanism + first real catch): installed 2.1.300 beside 2.1.337 on the VM, ran the matrix under each, `version-delta.py` flagged a **real** delta — `InstructionsLoaded` fired on a baseline `-p` turn in 2.1.300 (9 hooks) but not in 2.1.337 (8). Logged in `knowledge/CHANGES-BY-VERSION.md`. Also hardened the detector against a version-stamp false positive. Remaining: run the full matrix (not just a subset) across versions each release. |
| Platform differences (Linux/macOS/Windows, IDE extensions) | 🔴 | scope later |

## 4. Per-release re-verification

A tool that ships multiple times a week needs the matrix re-run against every new version to stay accurate.
**Built and tested (2.1.337); see `tests/CI.md`.**

- 🟢 Deterministic pass: `tests/overnight/run-matrix.sh` runs the fast verdict-emitting set (t00/t01/t02b/t02c/t08–t16)
  against the installed `claude`, appends to `results.jsonl`. Portable to CI via `CLAUDE_CODE_OAUTH_TOKEN`. Wrapper
  verified end-to-end on the VM.
- 🟢 Drift detector: `tests/version-delta.py` compares the two most recent `cc_version`s per test id and flags any
  row whose verdict/observed changed (exit 3). Proven on a two-version fixture (catches verdict flip + observed-only
  change; STABLE on identical).
- 🟢 CI trigger: `.github/workflows/verify-release.yml` — `repository_dispatch:claude-release` (from a release-watcher)
  + daily cron + manual dispatch; installs the release, runs the matrix, fails on drift. **Inert until you add a
  `CLAUDE_CODE_OAUTH_TOKEN` repo secret** — committed as a ready-to-enable template.
- ⬜ Remaining: wire a release-watcher to post the `claude-release` dispatch; a human-readable
  `knowledge/CHANGES-BY-VERSION.md` populated the first time a drift is caught; pin an exact version in the installer
  step if/when the installer supports it.


## Local interactive rotation reference (2026-12-21)

Published separately from the Linux headless pattern under `reference-configs/local-rotation/`.
The deployed macOS baseline completed live quota-triggered account handoffs and Telegram replies;
portable code has credential-free decision/process/installer tests. CI is configured on Linux/macOS.
Remaining: fresh-install live-provider qualification on other machines/CLI releases, future Telegram
plugin-layout compatibility, and formal delivery/idempotency guarantees. Raw non-tmux sessions and
ambiguous/unsafe handoffs remain outside automatic coverage. No exactly-once external-effect claim.
