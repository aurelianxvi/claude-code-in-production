# Test results

> **See [MATRIX.md](MATRIX.md) for the comprehensive empirical matrix** (every area, doc-claim vs OBSERVED,
> mismatches first). This file is the original smaller smoke suite (`run-tests.sh`); the per-area scripts
> (`test-auth.sh`, `test-settings.sh`, `test-settings-extra.sh`, `test-headless.sh`, `test-permissions.sh`,
> `test-model.sh`, `test-mcp-hooks.sh`, `test-updates.sh`, `test-limit-parser.py`) back MATRIX.md.
>
> The four doc-vs-reality mismatches found: **M1** broken settings dropped silently in `--output-format json`;
> **M2** bad `apiKeyHelper` key retries forever (stall); **M3** one wrong-typed key drops the whole settings file;
> **M4** `permission_denials` only lists tool calls the model actually attempted.
>
> Note: the per-area scripts write scratch `*.json`/`*.err` into the tests/ cwd while running; clean with
> `find tests -maxdepth 1 -type f ! -name '*.sh' ! -name '*.py' ! -name '*.md' -delete`. The isolated
> `CLAUDE_CONFIG_DIR`s (under `mktemp -d`) are auto-removed on exit.

Harness: `run-tests.sh`. Environment: a local workstation, Claude Code **2.1.336**, model `sonnet` (= claude-sonnet-5-5).
Run 2026-12-04. All tests run in a throwaway `CLAUDE_CONFIG_DIR` (`mktemp -d`); no live service touched.
Reproducible: re-running the harness gave identical outcomes.

| # | What it proves | Result |
| :- | :- | :- |
| 1 | Headless `claude -p --output-format json` works; exit 0; returns a result | PASS — `result:"Hi!"`, `is_error:false`, exit 0. Without `</dev/null`, a `no stdin received in 3s` warning fires → always redirect stdin in a service. |
| 2 | `--resume <session-id>` gives real conversation continuity | PASS — taught `PLATYPUS` in turn 1, recalled it in turn 2 via `--resume`; same `session_id`. |
| 3 | A gated command in manual `-p` is **denied, not hung** | PASS — `touch proof.txt` → 1 entry in `permission_denials`, run finished (`is_error:false`), **file not created**. (A safe read-only cmd like `echo` is auto-approved even in manual mode — denial applies to things that would *prompt*.) |
| 3c | `--permission-prompts none` denies would-be prompts without hanging | PASS — `touch` denied (1 denial), run completed. |
| 4 | settings.json `env` block overrides a shell export | PASS — shell `CC_PRECEDENCE_TEST=from_shell_env` + settings `env` `from_settings_json` → child saw `from_settings_json`. |
| 5 | `ANTHROPIC_API_KEY` outranks `CLAUDE_CODE_OAUTH_TOKEN` in `-p` | PASS — valid OAuth token + bogus API key → exit 1, `is_error:true`, `api_error_status:401`, `result:"Invalid API key · Fix external API key"`. This is why a server must scrub `ANTHROPIC_API_KEY`. |

## Full JSON result shape (captured from test 1, fields a supervisor uses)

```
session_id, result, is_error, subtype("success"), num_turns, terminal_reason("completed"|"api_error"),
total_cost_usd, modelUsage{<model>:{contextWindow:1000000,...}}, permission_denials[], type("result"),
api_error_status, api_error_type, usage{...}
```

## What was NOT tested here (and why)

- **Actual usage-limit stall / reset-time parse** — can't force a weekly limit on demand without burning the account.
  The parse regex is taken verbatim from the live server code and documented in knowledge/08; mechanics beyond that
  are marked `[UNVERIFIED]`.
- **Token rotation across a pool** — would require multiple accounts; the mechanism is documented from the live
  pattern (reference-configs/supervisor-pattern.md) but not exercised here.
- **systemd unit on Linux** — not run on a local workstation; the unit is a verbatim copy of a production server unit.
- **tmux TUI failure** — a known failure mode, not reproduced (would mean running a fragile interactive session; the
  whole point is to avoid it).
