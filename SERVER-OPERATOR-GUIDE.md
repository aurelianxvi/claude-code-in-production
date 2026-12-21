# Running Claude Code on a server — the operator's guide

The distilled, load-bearing rules for running Claude Code **headless, unattended, on a Linux server**, flawlessly.
Every rule here was verified by hands-on test on a real install (2.1.337); this is the operational distillate of the
full `knowledge/` reference + `tests/MATRIX.md`. No test minutiae — just what you must get right. Deep-dive pointers
in brackets, e.g. `[02]` → `knowledge/02-authentication-and-tokens.md`.

> Drop-in: this file is meant to be pasted into a server's `CLAUDE.md` (or loaded as a skill). It is the unit teams
> consume; the repo is the backbone that keeps it current. Pinned to **2.1.337** — the product drifts, so re-check
> against `CHANGES-BY-VERSION.md` when the installed version moves.

## 1. Run mode — one pattern, and only one
- **Use a supervisor loop over `claude -p --resume <id>` under systemd.** It is the only mode where you own process
  lifetime, exit codes, reset-time sleep, and auth source, and it survives reboot. `[05]`
- **One writer per session id.** A second `-p --resume` against a live session exits 1. `[11]`
- **Do NOT use for unattended work:** `--bg` (dies on reboot; needs cwd-trust + bypass-accept seeded), `--cloud`
  (create is interactive-only), `remote-control`/`--teleport`/IDE (interactive; remote-control also *refuses* a
  headless token — see §2). `[11]`

## 2. Auth — token scope is the thing that bites
- Put the token in **`$CLAUDE_CONFIG_DIR/settings.json` `env`**, one config dir **per seat**. `[02][03]`
- **Headless OAuth / `setup-token` tokens are inference-only.** Fine for `-p`, MCP, hooks, background sessions.
  **Refused** for Remote Control and any account-scope op ("requires a full-scope login token") — those need an
  interactive `claude auth login`. Don't plan server automation around them. `[02][11 §3.0a]`
- `ANTHROPIC_API_KEY` outranks the OAuth token for `-p`. A **dead token fails loud** (`is_error:true`,
  `api_error_status:401`) → identify/quarantine the credential or apply a separate auth-failover policy; do not classify it as exhausted quota. `[02][12]`
- **Token pool:** distinct accounts have separate account quotas; multiple tokens on one account share quota.
  Same-org swaps retained cache in the recorded test, but TTL/prefix changes can still miss. `[02]`
- **A rotation must select the effective credential:** on the next fresh process, pass the selected seat's
  `CLAUDE_CONFIG_DIR` and explicit `--settings`; shell-only changes may lose to settings. Share resume history,
  keep one writer, and do not rewrite another live session's credential pin. `[02]`

## 3. Headless I/O — gate on the right fields
- Invoke: `claude -p --output-format stream-json --verbose …`. `[12]`
- **Gate success on `is_error` + `api_error_status`, NOT on `subtype`.** Exit code 1 is overloaded (auth, overload,
  bad flag all collide on 1). `[12]`
- **A prompt that starts with `-` is parsed as a flag** → pass it after a `--` separator. `[04]`
- Every result carries a `rate_limit_event` with live `five_hour`/`seven_day` utilization + epoch `resetsAt` — use it
  to sleep to reset, not guesswork. `[08][12]`

## 4. Settings traps (silent, costly)
- A **broken `settings.json` is dropped silently** under `--output-format json` (exit 0, empty stderr) — your token
  `env` and deny rules vanish with no warning. Validate before trusting. `[03] M1`
- **One wrong-typed top-level key drops the *entire* file**, not just that key. `[03] M3`
- An `apiKeyHelper` returning a **bad key retries forever** (no fast fail) → headless stall. `[02] M2`
- Keep settings **where the session can't write to them.** `[03]`

## 5. Permissions — never wedge on a prompt
- **Headless default mode is risk-aware** (reads/`echo` run; `Write`/`rm`/`touch` are denied). For a server, prefer
  **`bypassPermissions` + `permissions.deny`** — both *enforce* (deny wins in every mode, even bypass). `[06][14]`
- **`auto` is now the product-default mode** = an AI classifier (risky/injection calls blocked, safe ones run). Know
  it's there; for deterministic servers, set the mode explicitly. `[06]`
- **Deny `AskUserQuestion`** and set `--permission-prompts none` — interactive menus freeze an unattended session.
  `[06]`
- Tool gating precedence: **`permissions.deny` > `permissions.allow` > mode.** `--tools X Y` is a whole-set
  **allowlist**; `--disallowedTools` / `deny` hard-block even under bypass. `[14]`

## 6. MCP / hooks / plugins
- **Project MCP loads from `.mcp.json`**, NOT a project `settings.json` `mcpServers` block (which doesn't load under
  `-p`). Gate health on **`mcp_servers[].status`**, not `mcp_server_errors` (null even on failure). `MCP_TIMEOUT`
  bounds the handshake; `--strict-mcp-config` loads only what you pass. `[07][14]`
- Hooks **do** run under `-p` (the full event set); surface them with `--include-hook-events`. `[07][13]`

## 7. Context, cache, limits
- The model sees a **bounded working context, not the full transcript.** Auto-compaction inserts a boundary near the
  threshold — **now 400K by default** (was 1M). `[10]`
- **Operational cache TTL ≈ 1 hour; polling ≤ 20 min keeps a session warm indefinitely** (sliding refresh). `[10]`
- Usage limits are shared 5h/7d; **never downgrade the model on a transient safeguard flag** — retry same model. `[08]`

## 8. Install / update
- Native installer; **pin the version**; an update **needs a restart** to take effect. Mind the **login-shell PATH
  trap** (unit must resolve the right `claude`). `[01][09]`

---
**Full reference:** `knowledge/INDEX.md` · **Proof:** `tests/MATRIX.md` · **Stay current:** `CHANGES-BY-VERSION.md`
and the re-run harness (`tests/overnight/run-matrix.sh` + `tests/version-delta.py`).

For the separate macOS interactive tmux/Telegram deployment, see [local-rotation](reference-configs/local-rotation/).
Its quota-triggered shutdown/recovery guards differ from this Linux headless service pattern.
