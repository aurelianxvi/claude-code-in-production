# Claude Code in production — a test-verified operator's reference

A reference for running [Claude Code](https://code.claude.com) **headless, unattended, and at scale** on Linux
servers: authentication and token pools, usage-limit survival, prompt-cache behavior, settings precedence,
and running it as a resilient service.

Every load-bearing claim is either tagged as doc-sourced or backed by a **reproducible test against a real
install**, and the test harness ships with it. Don't trust it — run it.

> **Scope, stated honestly.** This covers the **operational / headless-server domain** thoroughly. It is *not*
> (yet) a complete reference for every Claude Code feature — see [`ROADMAP.md`](ROADMAP.md) for exactly what is
> verified, what is still doc-sourced, and what is untested. Better to cover a smaller surface completely than to
> claim the whole product and be wrong.

## Start here

- **[`knowledge/INDEX.md`](knowledge/INDEX.md)** — the knowledge base, one topic per file, with the one-paragraph
  "if you read nothing else" answer.
- **[`tests/MATRIX.md`](tests/MATRIX.md)** — the empirical matrix: one row per real `claude` invocation,
  doc-claim vs **OBSERVED**, mismatches first. This is the source of truth; the prose explains it.
- **[`reference-configs/`](reference-configs/)** — annotated settings.json / systemd units / supervisor loops
  that actually work.

## Token rotation

The [authentication chapter](knowledge/02-authentication-and-tokens.md) explains the account pool and credential
precedence. Use the [corrected headless pattern](reference-configs/supervisor-pattern.md) for Linux supervisors,
or the [local interactive reference](reference-configs/local-rotation/) for macOS tmux sessions and Telegram.
The latter includes sanitized tools, an installer that defaults to disabled, and offline/process regression tests.
Neither is a built-in Claude rotator; see their coverage and recovery limits before deployment.

## The divergences that matter (where reality ≠ the docs)

Tested on Claude Code 2.1.336 / 2.1.337:

- **M1** — a broken `settings.json` is dropped **silently** under `--output-format json` (exit 0, empty stderr).
- **M2** — an `apiKeyHelper` returning a *bad* key **retries forever** instead of failing fast → headless stall.
- **M3** — one wrong-typed top-level key drops the **entire** settings file, not just that key.
- **M6** — the usage-limit notice names a tz by **name** (`resets 9pm (America/New_York)`), not `(UTC)` — a naive
  `(UTC)`-only parser silently mis-waits. Read the epoch `resetsAt` from the stream-json `rate_limit_event` instead.
- **M8** — adding `--bare` to an OAuth-token session silently logs it out (401 every turn).
- **Prompt cache** is **org/workspace-scoped** with a **graded ~1-hour TTL** (not 5-minute): a resume is cheap for
  ~1 h, the static system+tools prefix is effectively always warm and shared org-wide, and polling ≤20 min keeps a
  session fully warm indefinitely.
- **Hooks** — the public docs list ~9 hook events; the 2.1.337 binary defines **35**, and `settings.json` accepts
  all of them (incl. undocumented ones like `PostToolBatch`, `MessageDisplay`) **with no validation warning**. 8
  fire on an ordinary headless turn, 12 confirmed firing once their trigger occurs.
- **MCP / plugin error fields are unreliable as a CI signal** — a broken MCP server leaves `mcp_server_errors`
  **null** and the run still reports success; the real signal is `mcp_servers[].status != "connected"`. For plugins,
  a *corrupt* manifest sets `plugin_errors` but a *missing* one loads a do-nothing plugin silently — so gate on
  presence in `plugins[]`, not just the error array.
- **`--bg` background sessions are real interactive sessions** (so `--bg`+`-p` is rejected), and on a server need
  two flags pre-seeded in `.claude.json` to start unattended: `bypassPermissionsModeAccepted` and the per-cwd
  `hasTrustDialogAccepted`.
- **The Agent SDK's `can_use_tool` callback is NOT a reliable tool gate headless.** In headless/`-p` `default`
  permission mode a built-in tool (e.g. `Bash`) **auto-runs** and the callback is never consulted (`permission_denials`
  stays empty) — there's no interactive prompt to intercept. `can_use_tool` only fires for tools the CLI would stop to
  ask about (MCP tools, tools outside the allow-set). To actually block a built-in, use a **`PreToolUse` hook** (which
  does fire) or a narrowed allow-set. A `settings.json` `permissions.defaultMode:bypassPermissions` shadows the
  callback entirely. Also: the SDK's programmable `hooks=` dict accepts only **10** of the 35 hook events.

Full list and evidence in the matrix.

## Provenance legend

Every claim carries its source so you can weigh it:

| Tag | Meaning |
| :- | :- |
| ✅ **VERIFIED** | Reproduced by a test in `tests/` against a real install. |
| `[DOC]` | From official docs / `claude --help` / release notes; not yet re-verified here. |
| `[CAPTURED]` | From a real captured output, interpretation not yet adversarially tested. |
| `[UNVERIFIED]` | Stated for completeness; we have not confirmed it. Treat with suspicion. |

Version pinning matters: Claude Code ships often. Each claim notes the version it was verified on.

## Reproduce

```bash
# requires a Claude Code install + an OAuth token in the environment
tests/run-tests.sh            # the scripted matrix (auth, settings, headless, limits, permissions, ...)
# long-running behavioral battery (prompt-cache TTL, idle compaction) runs in an isolated VM:
tests/overnight/run-battery.sh
```

## Contributing / disputing a claim

Found something we got wrong, or a case we didn't test? Open an issue with the exact `claude` command, version,
and the output. A claim without a reproduction is a hypothesis, not a finding — that rule applies to us too.

---

*Not affiliated with Anthropic. "Claude Code" is Anthropic's product; this is an independent operator's reference.*
