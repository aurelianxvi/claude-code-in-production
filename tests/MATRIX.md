# Claude Code empirical test matrix

Docs treated as a hypothesis, not truth. Every row below is a REAL `claude` invocation on a local workstation
(**Claude Code 2.1.336**, model `sonnet`=claude-sonnet-5-5 unless noted), run in an isolated throwaway
`CLAUDE_CONFIG_DIR`; no reference deployment service touched; tokens redacted. Reproduce with the scripts named
in each row (`tests/test-*.sh`, `tests/test-limit-parser.py`). Date: 2026-12-04.

Legend: **MATCH** = observed behavior matches the official docs. **MISMATCH** = docs say/imply X, reality is Y.
**NUANCE** = true but easy to get wrong / not stated plainly in docs.

---

## ⚠️ MISMATCHES & SHARP SURPRISES (read first)

| # | Area | Doc claim | OBSERVED reality | Why it bites a server |
| :- | :- | :- | :- | :- |
| **M1** | Settings / headless | A `-p` run skips a broken user/project/local settings file and **"stderr lists what didn't load or was skipped."** | TRUE only with `--output-format text`. With **`--output-format json`** (the normal automation mode): a broken settings file is dropped **silently** — exit 0, `is_error:false`, **stderr = 0 bytes** (case SX3b). The whole file is lost, including its `env` token block and permission rules. | You deploy a settings.json with a typo; a json-mode `-p` service keeps running with **no token env and no deny rules** and never tells you. Classic "auth is suddenly wrong / my deny stopped working." Validate with `claude doctor` after every edit. |
| **M2** | Auth / apiKeyHelper | Docs: `apiKeyHelper` failures make "requests fail … within three attempts." | That's only for a helper that errors/times-out/prints nothing. A helper that **succeeds but returns a bad key** does NOT fail fast — observed **8+ `api_retry` (`authentication_failed`) events and still looping at 170 s** → the `-p` run stalls, doesn't exit (case A5). | A rotated/expired credential from a vault helper **hangs the headless run** instead of erroring out. Needs its own wall-clock timeout + stall watch. |
| **M3** | Settings scope | Easy to assume a single bad *entry* is dropped and the rest of the file stays. | A single **wrong-typed top-level key** (`cleanupPeriodDays:"notanumber"`) drops the **ENTIRE file** (SX3), bypass lost → command denied. (An *unknown* key SX1 is tolerated; a malformed *permission rule* drops only that entry per docs — but a type error on a known key nukes the whole file.) | One stray value type in settings.json silently disables your whole config for that run. |
| **M4** | `permission_denials` field | Natural assumption: it lists everything a deny rule/mode blocked. | It lists only tool calls the **model actually attempted** and that were then denied. Same deny rule gives `1` when the model tries the command (case "deny-manifest") and `0` when the model declines to try it (SX4) — even though enforcement (file not created) is identical. | A CI gate keyed on `permission_denials` being non-empty will miss blocks the model chose not to attempt. Gate on the outcome, not this array. |
| **M5** | Headless prompt parsing | Docs' `-p` examples always pass a plain-text prompt; none mention escaping. | A prompt whose text **begins with `-`** (e.g. a bullet list "- do X") is parsed by the CLI as an **unknown option**: `error: unknown option '- say hi'`, exit 1, empty stdout (found live in the VM systemd deploy, TEST B). | A supervisor that formats work items as `- item` or `--flag-like` text crashes every turn with no result. Pass the prompt after a `--` separator: `claude -p <flags> -- "<prompt>"`, or never let it start with `-`. |
| **M6** | Usage-limit reset parser | A common auto-rotation approach assumes the notice ends `resets H:MM(am\|pm) (UTC)` — a regex that requires a literal `(UTC)`. | **NOW TESTED on a real exhausted token** (burned to completion 2026-12-04). The actual 5-hour-limit notice is verbatim `You've hit your 5-hour limit · resets 2:40pm (America/New_York)` — a **tz NAME, not `(UTC)`**. The regex `…resets\s+(\d{1,2})(?::(\d{2}))?\s*([ap]m)\s*\(UTC\)` returns **`None`** against it (proven). | A supervisor using that regex extracts **no** reset time from the real notice → falls back to a flat 120 s wait and re-hits the wall repeatedly for up to ~5 h. **Fix:** stop parsing prose — read the machine-readable epoch `rate_limit_info.resetsAt` (and `unifiedWindows.{five_hour,seven_day}.resetsAt`) from the `--output-format stream-json` `rate_limit_event` / `result` JSON. If prose must be parsed, accept any `([A-Za-z_/]+)` tz token, not just `UTC`. |

| **M7** | Workspace trust / permissions | Easy to assume `-p` (which skips the trust *dialog*) therefore honors your settings. | **VERIFIED 2026-12-04:** an **untrusted** workspace **silently drops** `permissions.allow` AND `permissions.additionalDirectories` from the applicable settings.json even under `-p` — incl. the USER-level `~/.claude/settings.json`. Captured stderr: `Ignoring 4 permissions.allow entries … this workspace has not been trusted` (nothing at all under `--output-format json`, cf. M1). **Non-interactive fix (verified):** set `projects["<abs-path>"].hasTrustDialogAccepted:true` in `$CLAUDE_CONFIG_DIR/.claude.json` → warnings gone, rules honored. Also required before `--bg` will start. | Provision a server, point `-p --resume` at it, and your allow-list + extra dirs vanish with only a one-line stderr hint. Pre-seed `hasTrustDialogAccepted` per path as part of deploy. Evidence: `tests/ctx/trust-and-io-findings.md`. |
| **M8** | Auth / `--bare` | KB 02/05 recommend `CLAUDE_CODE_OAUTH_TOKEN` in settings `env`. Natural to assume `--bare` (the "clean" mode) still honors it. | **VERIFIED 2026-12-04:** `--bare` **ignores OAuth entirely.** Same token in env: normal `auth status` → `loggedIn:true, authMethod:oauth_token`; `--bare auth status` → `loggedIn:false, authMethod:none`. Bare auth is strictly `ANTHROPIC_API_KEY`/`apiKeyHelper` via `--settings`. | Add `--bare` to an OAuth-token supervisor and every turn is silently logged-out/401. An OAuth-token pattern must NOT use `--bare` (or must switch to an API key). Evidence: `tests/ctx/trust-and-io-findings.md`. |

Everything else tested **matched** the docs — including several claims worth having proven (system-prompt freeze on
resume, concurrent-resume message loss, the project-settings bypass trap). Those are in the full matrix below.

Also confirmed this session: `-p --output-format stream-json` **requires `--verbose`** (errors otherwise) — KB 04 correct. `claude daemon` is a real hidden supervisor command. Context/compaction mechanics fully verified — see `knowledge/10-context-and-compaction.md`.

---

## AUTH  (tests/test-auth.sh)

| Case | Checks | Command (essentials) | Doc claim | OBSERVED | Verdict |
| :- | :- | :- | :- | :- | :- |
| A1 | OAuth-token-only | `env:{OAUTH} bypass`, no API key, `-p --output-format json` | OAuth token authenticates | exit 0, `is_error:false`, result "Hi!" | MATCH |
| A2 | bogus API-key only | `ANTHROPIC_API_KEY=sk-ant-api03-BOGUS` | API key used; bad key → 401 | exit 1, `is_error:true`, `api_error_status:401`, "Invalid API key" | MATCH |
| A3 | valid OAuth **+** bogus API key | both in env | API key outranks OAuth (#3 > #5); used in `-p` | exit 1, 401 "Invalid API key" — **API key wins** | MATCH |
| A4 | settings `env` token vs shell token (valid in settings, bogus in shell) | token in settings `env`, bad one exported | settings `env` overrides shell | exit 0, success → **settings env wins** | MATCH |
| A4b | reverse (bogus in settings, valid in shell) | — | settings `env` overrides shell | exit 1, 401 → settings env wins (even when it's the bad one) | MATCH |
| A5 | `apiKeyHelper`(bogus) + valid OAuth | settings `apiKeyHelper` echoes bad key | helper (#4) outranks OAuth (#5) | auth fails on the helper key (not OAuth) → helper used; **but retries forever, no fast fail** | MATCH (precedence) / **MISMATCH M2** (stall) |
| A6 | unknown CLI flag | `--totally-unknown-flag` | reports error to stderr before run | exit 1, stderr `error: unknown option '--totally-unknown-flag'` | MATCH |

> [UNTESTABLE-NEED-KEY] "valid `ANTHROPIC_API_KEY` only" — we hold OAuth tokens (`sk-ant-oat01`), not a Console
> API key (`sk-ant-api03`). Needs a real Console key to exercise the success path.

## SETTINGS  (tests/test-settings.sh, tests/test-settings-extra.sh = authoritative)

| Case | Checks | Doc claim | OBSERVED | Verdict |
| :- | :- | :- | :- | :- |
| S1 | deny beats allow (same rule) | deny wins in every mode | `touch` denied though also allowed; 1 denial, file ABSENT | MATCH |
| SX1 | unknown top-level key | (schema may lag; unknown tolerated) | file CREATED, no notice → **key ignored, file loads** | MATCH |
| SX2 | malformed JSON (trailing comma) | file skipped, stderr notice | BLOCKED; stderr "These settings did not load … Invalid or malformed JSON" (text mode) | MATCH |
| SX3 | wrong value type on known key | rejected value → file skipped | BLOCKED; stderr names `cleanupPeriodDays`; **whole file dropped** | MATCH / **M3** |
| SX3b | same broken file + **json** output | stderr lists what didn't load | **exit 0, is_error false, stderr 0 bytes — silent** | **MISMATCH M1** |
| S3/SX-env | `env` block vs shell export | settings `env` overrides shell | child `printenv` → `from_settings` | MATCH |
| S4 | `--settings` overrides file (model) | command-line scope beats files | file `haiku` + `--settings {model:sonnet}` → ran claude-sonnet-5-5 | MATCH |
| SX4 | deny-rule block populates `permission_denials` | (assumed) | enforced (BLOCKED); array = 1 when attempted, 0 when model declines | MATCH / **NUANCE M4** |
| SX5 | list MERGE user+project deny | allow/deny lists merge across scopes | user-deny(touch)+project-deny(mkdir) → **both BLOCKED**, 2 denials | MATCH |

## HEADLESS  (tests/test-headless.sh)

| Case | Checks | Doc claim | OBSERVED | Verdict |
| :- | :- | :- | :- | :- |
| H1 | `--output-format text` | plain text | exit 0, body "Hi!" | MATCH |
| H2 | `--output-format stream-json` | ndjson events incl. a `result` | types seen: `system`,`assistant`,`rate_limit_event`,`result` (note: `rate_limit_event` type exists) | MATCH |
| H3 | stdin wait | "no stdin in 3s, proceeding" | with `</dev/null`=2 s; open fifo no data → claude proceeds at ~3 s (own wait 4.9 s), does NOT block for the 30 s writer; warning fired | MATCH |
| H4 | `--resume` continuity | resumed session keeps context | taught PLATYPUS turn 1, recalled it turn 2, same session_id | MATCH |
| **H5** | changed `--append-system-prompt` on resume | frozen until compaction (snapshot on) | turn-1 appended "end with ZEBRA", turn-2 appended "end with GIRAFFE" → reply ended **"ZEBRA"** (frozen) | **MATCH (proven)** |
| H6 | `-p --continue` | continue most-recent in cwd (incl. `-p` sessions) | recalled 4242 | MATCH |
| **H7** | concurrent two `--resume` on one id | messages lost (no internal lock) | both reused same id; final recall had CRIMSON, **OTTER lost** → 1 of 2 concurrent writes dropped | **MATCH (proven)** |
| H8 | `--session-id <uuid>` | use that id | requested == returned | MATCH |
| H9 | invalid model id | fails | exit 1, `is_error:true`, **`api_error_status:404`**, `[claude-code:unrecognized_model]` | MATCH |
| H10 | `--max-turns 1` on multi-step task | limit agentic turns | exit 1, `subtype:error_max_turns`, `num_turns:2`, `is_error:true` | MATCH (note non-zero exit + num_turns=2) |
| H11 | `--json-schema` | result in `structured_output` | exit 0, `structured_output:{"capital":"Paris"}` | MATCH |

## PERMISSIONS  (tests/test-permissions.sh)

| Case | Checks | Doc claim | OBSERVED | Verdict |
| :- | :- | :- | :- | :- |
| P1 | `-p` default start, gated `touch` | starts Manual; would-be-prompt denied, not hung | 1 denial, is_error false, file ABSENT, run finished | MATCH |
| P2 | `echo` in default | read-only set auto-approves | 0 denials, command ran | MATCH |
| P3 | `bypassPermissions` (user settings) | runs without prompt | 0 denials, file CREATED | MATCH |
| P4 | `--permission-prompts none` | denies would-be prompts | 1 denial, file ABSENT | MATCH |
| P5 | `--dangerously-skip-permissions` | == bypassPermissions | 0 denials, file CREATED | MATCH |
| P6 | `acceptEdits` Write | edits without prompt | 0 denials, notes.txt CREATED | MATCH |
| **P7** | `defaultMode:bypassPermissions` in **project** settings | does NOT take effect from project/local | 1 denial, file ABSENT → **bypass ignored, started Manual** | **MATCH (proven trap)** |
| P7b | same in **user** settings (control) | applies from user | 0 denials, file CREATED | MATCH |
| P8 | `--disallowedTools "Bash"` | removes the tool | model: "I don't have a Bash tool" | MATCH |

## MODEL  (tests/test-model.sh)

| Case | Checks | OBSERVED | Verdict |
| :- | :- | :- | :- |
| M-sonnet/opus/haiku | alias resolution + context | `claude-sonnet-5-5` / `claude-opus-5-5` / `claude-haiku-5-5`, all `contextWindow:1000000` | MATCH |
| M-opus1m / M-sonnet1m | `[1m]` suffix | resolves to same 5-5 ids, 1000000 window → **`[1m]` is a no-op on current models** (they default to 1M) | MATCH |
| M-full | full-id pin | `claude-sonnet-5-5` honored | MATCH |
| M-bad | invalid id | exit 1, `is_error:true`, `api_error_status:404`, `[claude-code:unrecognized_model]` | MATCH |

## MCP / PLUGINS / HOOKS  (tests/test-mcp-hooks.sh)

| Case | Checks | Doc claim | OBSERVED | Verdict |
| :- | :- | :- | :- | :- |
| MC1 | zero-MCP default (isolated dir) | only configured servers connect | `system/init` → `mcp_servers: []` | MATCH |
| MC2 | SessionStart hook under plain `-p` | hooks run in `-p` (not `--bare`) | marker file FIRED | MATCH |
| MC3 | SessionStart hook under `--bare` | bare runs no hooks | marker NOT_FIRED | MATCH |
| MC4 | PreToolUse deny-hook under `-p` **bypass mode** | hooks decide before the call | Bash blocked: "A PreToolUse hook blocked it" (1 denial) → **hook overrides bypass** | MATCH |

## MODEL LIMIT PARSER  (tests/test-limit-parser.py)

| Case | Checks | OBSERVED | Verdict |
| :- | :- | :- | :- |
| L1–L7 | live supervisor's reset-time regex vs notice strings | matches only the exact shape `hit your … limit … resets H[:MM](am|pm) (UTC)`; non-UTC tz and alternate phrasings NOT matched → supervisor falls back to a flat 120 s wait | PARSER OK on UTC-shaped input |
| **L8 — NOW TESTED (real exhausted token)** | the REAL current notice vs the live regex | Notice (verbatim, identical across 15 concurrent burners + text/json/stream-json/`--debug`): `You've hit your 5-hour limit · resets 2:40pm (America/New_York)`. Live regex → **`None`**. Exit **1**. `--output-format json`/`stream-json`: `is_error:true`, `subtype:"success"`, `api_error_status:429`, `api_error_type:"rate_limit_error"`, `api_error:"usage_limit_reached"`, `api_error_origin:"first_party"`, `terminal_reason:"api_error"`. `rate_limit_event` fires with `status:"rejected"`, `rateLimitType:"five_hour"`, `resetsAt:1796413200` (= 2026-12-04 19:40 UTC = 2:40pm America/New_York), `unifiedWindows.five_hour.utilization:1.47, surpassedThreshold:1`, `seven_day.status:"allowed"`. No Retry-After exposed by the CLI (`--debug` prints only the notice line). Raw: `tests/limit/`. | **MISMATCH M6** |

> **RESOLVED — was [UNTESTABLE-WOULD-BURN-ACCOUNT].** The actual current usage-limit notice wording was captured on
> 2026-12-04 from a disposable token burned to exhaustion. The live wording **differs** from the regex shape (tz name
> `(America/New_York)`, not `(UTC)`) → the supervisor silently loses the real reset time and waits only 120 s. See M6.
> Robust source = the machine-readable `rate_limit_info.resetsAt` epoch in the stream-json `rate_limit_event`.

## UPDATES / VERSION  (tests/test-updates.sh)

| Case | Checks | OBSERVED | Verdict |
| :- | :- | :- | :- |
| U1 | `DISABLE_AUTOUPDATER` in settings env | `claude doctor`: `Auto-updates: disabled (set by env: DISABLE_AUTOUPDATER)` | MATCH |
| U1b | default | `Auto-updates: enabled`, `Auto-update channel: latest` | MATCH |
| U2 | `autoUpdatesChannel:stable` + `minimumVersion` | accepted, doctor exit 0, no errors | MATCH |
| U3 | version | `2.1.336 (Claude Code)` | — |

## TEST A — deferred update / rollback (a disposable Ubuntu 24.04 Lima VM, real systemd, aarch64; tests/test-a.sh)

Run on a disposable VM so a real update could be triggered. Native install, user `appuser`, home `/home/appuser`.

| Case | Checks | Doc claim | OBSERVED | Verdict |
| :- | :- | :- | :- | :- |
| TA-install-warn | native installer PATH behavior | install dir may not be on PATH | installer **itself warned**: "Native installation exists but ~/.local/bin is not in your PATH" | MATCH (confirms PATH trap at install) |
| TA-rollback | how to get an OLDER version | `claude install [version]` accepts a version | `claude install 2.1.300` downgraded from 2.1.336 → symlink repointed to `versions/2.1.300`, `claude --version`=2.1.300; both versions kept on disk | MATCH — **rollback mechanism = `claude install <exact-version>`** |
| TA-deferred | "update applies only on next start" | background/`claude update` takes effect next start; running session keeps old | OLD=2.1.300 running a 120 s `-p` job (`/proc/PID/exe`→`versions/2.1.300`); ran `claude update` → "Successfully updated from 2.1.300 to version 2.1.336"; **symlink moved immediately** to `versions/2.1.336`, fresh `claude --version`=2.1.336, **but the running process kept `/proc/PID/exe`→`versions/2.1.300`** | **MATCH (proven with real version strings)** |

Mechanics confirmed: the launcher `~/.local/bin/claude` is a symlink straight to the versioned binary; `claude update`
replaces the symlink target in place; a process already running holds the old binary file open (unaffected); the next
invocation resolves the new symlink. To adopt an update you must restart the process.

## TEST B — clean systemd deploy from scratch (same VM; tests/test-b.sh, supervisor + 2 unit files)

System units at `/etc/systemd/system/` running the `supervisor-pattern.md` loop as user `appuser`; token in the VM's
`~/.claude/settings.json` `env` (redacted). Two units: `cc-nopath.service` (no PATH) and `cc-session.service` (with PATH).

| Case | Checks | OBSERVED | Verdict |
| :- | :- | :- | :- |
| TB-pathtrap-fail | unit WITHOUT `Environment=PATH` | service starts, but supervisor's `claude` call → `CLAUDE NOT FOUND ([Errno 2] No such file or directory: 'claude')`; item requeued, never processed | **Trap confirmed** (systemd default PATH lacks `~/.local/bin`) |
| TB-pathtrap-fix | unit WITH `Environment=PATH=/home/appuser/.local/bin:...` | turn runs, `ok:true`, `result:"STORED"`, service `active` | MATCH (reference unit works) |
| TB-token-env | OAuth token only in `~/.claude/settings.json` `env`, none in unit | service authenticates and runs real turns; token never in the unit or `systemctl show` | MATCH |
| TB-resume | supervisor persists `session_id`, next item resumes | TURN 2 recalled the stored word "GECKO", same session_id | MATCH |
| TB-sigint | `KillSignal=SIGINT`, `systemctl restart` at idle | log: `cc-supervisor: stop signal -> clean exit` → Stopped → Started; no traceback; `session_id` intact before==after | MATCH (graceful) |
| TB-survives-restart | session continuity across a restart | TURN 3 after the restart recalled "GECKO" via the persisted session_id | MATCH |
| TB-prompt-dash | (incidental) prompt built as "- item" | crashed every turn `error: unknown option '- …'` until prompt passed after `--` | **MISMATCH M5** |

Divergences found in TEST B: **(1) M5** the `--` prompt guard (above). **(2)** a bug in the *flattened test* supervisor
(requeue target) — NOT in `reference-configs/supervisor-pattern.md`, which nests `.running` under the inbox so
`q.parent.parent == inbox`; the test script had `.running` beside the inbox so requeues orphaned to the base dir. Fixed
in `supervisor.py`; the reference pattern is correct as written. Lesson: **exercise the requeue path**, don't assume it.

Extra observation from `claude doctor`: long-lived tokens (`CLAUDE_CODE_OAUTH_TOKEN` / `setup-token`) are
**inference-only** — "Remote Control requires a full-scope login token … Long-lived tokens are limited to
inference-only." Confirms the setup-token caveat; a token-run server cannot use Remote Control or claude.ai connectors.

---

## Coverage summary

- **AUTH:** 6 cases + the apiKeyHelper stall. Precedence API-key > helper > OAuth > shell all confirmed by observation.
- **SETTINGS:** deny>allow, env override, --settings override, list-merge, and the broken-file drop behavior (incl. the silent-in-json mismatch).
- **HEADLESS:** text/json/stream-json, exit codes (0 / 1-auth / 1-flag / 1-404 / 1-max_turns), stdin wait, resume + continue + chosen id + fork-equiv, system-prompt freeze, concurrent-resume loss, json-schema.
- **PERMISSIONS:** all 6 modes + the project-settings bypass trap + disallowedTools.
- **MODEL:** alias resolution, 1M, full-id, invalid-id (404).
- **MCP/HOOKS:** zero-MCP default, hooks in -p, bare skips hooks, PreToolUse overrides bypass.
- **UPDATES:** disable/ channel/ minimumVersion observable via doctor.

## Untestable here (and what's needed)

1. **Valid `ANTHROPIC_API_KEY` success path** — needs a Console API key (`sk-ant-api03-…`); we only have OAuth tokens. [UNTESTABLE-NEED-KEY]
2. **Real usage-limit notice wording & reset-time behavior** — ✅ **NOW TESTED 2026-12-04** on a disposable token burned to exhaustion. Verbatim notice `You've hit your 5-hour limit · resets 2:40pm (America/New_York)`, exit 1, 429/`usage_limit_reached`, `rate_limit_event status:"rejected"` with epoch `resetsAt`. Live regex MISMATCH (M6, L8). Captures in `tests/limit/`.
3. **Token-pool rotation end-to-end** — ✅ **NOW TESTED 2026-12-04** on the VM with two accounts in the same Team org. Each `-p --resume` process reads the token FRESH: swap the settings.json token → the next fresh CLI process uses it without restarting the supervisor, and the resumed session recalls its context across the swap (stored word returned). A dead token fails LOUD (`is_error:true`, "Failed to authenticate. API Error: 401") → trivially detectable; a detect→rotate→continue wrapper recovers to the next pool token. **KEY:** prompt cache is **ORG-scoped** — rotating between same-org accounts kept `cache_read` warm (~18.5k), NOT cold. So rotate across accounts in the SAME org for independent 5h quotas + warm cache. The tested same-org swap retained the cache; this is not an always-warm guarantee because TTL expiry and changed prompt prefixes can miss too. A different org does not share that cache boundary. (battery t07) **Note:** the raw `results/results.jsonl` t07 record carries a wrong interpret string ("per-account, lost on swap") that contradicts its own numbers (warm 18,149 → post-swap 18,506); THIS row is authoritative — cache is org-scoped and survived the swap.
4. ~~"Update applies only on next start"~~ — **NOW TESTED** on the Lima VM (TEST A): confirmed with real version strings.
5. ~~systemd unit behavior on Linux~~ — **NOW TESTED** on the Lima VM (TEST B): PATH trap, token-from-settings auth, resume continuity, SIGINT graceful restart, session survival all confirmed.
6. **Managed/enterprise settings precedence** — ✅ **RESOLVED 2026-12-05** in a Team org admin console. Managed settings ARE real on this build — but **org-delivered, not a local file**: claude.ai → Admin settings → Products → **Claude Code → "Managed settings"** is a server-stored `settings.json` editor that overrides user+project settings across CLI/IDE/Desktop for the whole org. A minimal managed blob looks like `{"channelsEnabled": true}`. This explains the earlier VM result cleanly: the local `managed-settings.json` at `/etc/claude-code/` etc. had no effect and the 2.1.337 binary has no `managed-settings.json` string **because this Anthropic-served build fetches the managed layer from the org server, not disk** — the local-file path in the docs is for self-managed/Bedrock/MDM deployments. No model-restriction UI at Team tier (Enterprise or the managed settings.json schema only). Full writeup: `knowledge/03-settings-json.md`. (battery t04 + console)

---

## Overnight battery — 2.1.337 (2026-12-04/05), a disposable Lima VM

Self-resuming driver + watchdog; results in `tests/overnight/results/results.jsonl`. Fidelity note: two initial MISMATCHes were caught as **test-method artifacts**, not findings (t01 corrupted the file holding its own token; t04 used a wrong managed path) — fixed before recording.

| id | verdict | finding |
|----|---------|---------|
| t00-smoke | MATCH | auth + `-p` + stream-json gating all live on 2.1.337 |
| t01-config-silent-drop | MATCH | **M1 still live:** a malformed settings.json is dropped SILENTLY under `-p` (exit 0, no stderr); its `deny` rules just vanish (Bash ran). the top server config trap, unchanged. |
| t02-hook-events-p | SUPERSEDED by t02b | original 9-event probe found 6 firing; undercounted because its candidate list predated the full enum. |
| t02b-hook-events-full | ✅ VERIFIED (2.1.337) | **The hook-event enum is 35 events** (binary-extracted `Gc`, not the ~9 documented, not 34). settings.json accepts **all 35 with zero validation warnings** — even undocumented ones. On an ordinary `-p` turn (prompt + Bash + stop, bypass) exactly **8 fire**: SessionStart, UserPromptSubmit, PreToolUse, PostToolUse, **PostToolBatch**, **MessageDisplay**, Stop, SessionEnd. `PostToolBatch`+`MessageDisplay` are real but undocumented. The other 27 need their trigger (subagent / compaction / model-switch / permission-prompt / tool-failure / file-edit / skill / worktree), absent here — not proof they can't fire. Full 35-name list in `knowledge/07-mcp-plugins-hooks.md`. |
| t08-mcp-init | ✅ VERIFIED (2.1.337) | `system/init` MCP reporting under `-p`: zero→`mcp_servers:[]`; healthy→`{status:"connected"}` + tools as `mcp__<name>__<tool>`; broken→`{status:"failed"}`. **`mcp_server_errors` is `null` in ALL three cases**, and a failed server **does not fail the run** (`is_error:false`). ⇒ CI must gate on `mcp_servers[].status != "connected"`, not on `mcp_server_errors`. Corrects the prior [DOC] advice in `knowledge/07`. |
| t09-skills-p | ✅ VERIFIED (2.1.337) | Skills **are invocable under `-p`** two ways: a natural-language prompt makes the model call the **`Skill` tool_use** (`{"skill":"zzmarker"}`); passing **`/zzmarker` as the prompt** expands inline (NO tool_use) — both returned the skill's exact output. Custom user/project skill also shows up in `system/init.skills`. (non-bare; `--bare` skill resolution still untested.) |
| t02c-hook-triggers | ✅ VERIFIED (2.1.337) | Conditional hook events under `-p`: subagent→**SubagentStart+SubagentStop** fire; failing tool→**PostToolUseFailure** fires *instead of* PostToolUse; `/compact`→**PreCompact** fires (PostCompact does NOT); `Write`→**FileChanged does NOT fire** (tool edits aren't FileChanged); skill-with-Bash→**PreSkillShellCommand does NOT fire** (goes through normal Bash tool). ⇒ **12/35 confirmed firing** headless. |
| t10-plugins | ✅ VERIFIED (2.1.337) | **6 built-in plugins always load** (sec-default, agents-md, telemetry, privacy, plugin-authoring, verbs; `path:builtin`). `--plugin-dir` registers a local plugin + its skill under `-p`. **Corrupt manifest** → not loaded + `plugin_errors` SET; **missing manifest** → still loads named after the dir, `plugin_errors` null. Neither fails the run. CI gate = `plugin_errors` non-null AND presence-check `plugins[]`. |
| t11-bg-lifecycle | ✅ VERIFIED (2.1.337) | Background-agent lifecycle on a server: `--bg`+`-p` **conflict** (positional prompt only); `--bg`+bypass needs **`bypassPermissionsModeAccepted:true`** + M7 workspace trust pre-seeded in `.claude.json` (both avoid a one-time interactive step). start→auto-named→`agents --json`{id,name,status,state}→task side-effect ran→`logs`=**raw ANSI terminal replay**→`rm`→count 0. A bg session IS a real interactive session. |
| t12-subagent-model | ✅ VERIFIED (2.1.337) | A `--agents` subagent with `model:"haiku"` **runs on haiku** while the sonnet parent stays sonnet (confirmed from on-disk transcripts) ⇒ you can route subagent load to a different model's weekly limit. Spawn tool = **`Agent`**; stream surfaces `system/task_started|task_updated|task_notification` + subagent result as a `user` event w/ `parent_tool_use_id`; subagent turns/model are NOT in the main stream but are written to `projects/<slug>/<session>/subagents/agent-*.jsonl`. |
| t13-bare-skills | ✅ VERIFIED (2.1.337) | Resolves the doc conflict: `--bare` **does** give the model a `skills` list (19 built-ins) but **drops auto-discovered `.claude/skills/`** (custom `zzmarker` present non-bare→absent in bare; `schedule` also dropped). So bare = built-in skills only, no `.claude` auto-discovery. (`/name` invocation half needs an API key — bare ignores OAuth per M8.) |
| t14-agent-sdk | ✅ VERIFIED (SDK 0.2.190 / CLI 2.1.337) | Python Agent SDK is a typed wrapper over the installed CLI; `query()` works **headless with OAuth, no `ANTHROPIC_API_KEY`** (via `CLAUDE_CONFIG_DIR`). Event stream = CLI's: `SystemMessage(init)`→`AssistantMessage`→`RateLimitEvent`→`ResultMessage(is_error:false)`. So all CLI findings (auth, limits, cache) apply to SDK agents. SDK type exports independently confirm the **35-hook enum**. |
| t22-settings-behavior | ✅ VERIFIED (2.1.337) | settings.json keys take effect under `-p`: **`permissions.allow:["Bash(touch *)"]` flips a mutating cmd denied→RAN in default mode** (the fix for the t16f default-blocks-writes gotcha — whitelist precise commands without full bypass); **`permissions.deny:["Bash"]` DISABLES the tool** ("Bash tool is disabled", `permission_denials` empty — not a permission-denial); **`model:"haiku"`** → `init.model=claude-haiku-5-5`. |
| t21-mcp-http | ✅ VERIFIED (2.1.337) | **HTTP (streamable-http) MCP transport under `-p`**: `{"type":"http","url":".../mcp"}` → `status:connected`, tool surfaced as `mcp__httpmini__zzhttp`, model invoked it and got `ZZHTTP-OK-42` back (`is_error:false`). HTTP behaves identically to stdio for init reporting, tool naming, and the status gate — transport is transparent to the agent. (OAuth-gated HTTP still untested.) |
| t20-mcp-timeout | ✅ VERIFIED (2.1.337) | `MCP_TIMEOUT` (ms) bounds the MCP `initialize` handshake: a stdio server sleeping 5s → `status:failed` at `MCP_TIMEOUT=2000`, `status:connected` at `MCP_TIMEOUT=15000`. **`is_error` stays false both ways** — a timed-out server does NOT fail the run (same gate as t08: check `mcp_servers[].status`). Raise `MCP_TIMEOUT` for slow backends or they silently drop to `failed`. |
| t34-bg-attach-env | ✅ VERIFIED (2.1.337) | **Closes the interactive/self-hosted corners.** `claude --bg` starts a detached session iff cwd-trusted + `bypassPermissionsModeAccepted` (each missing → precise refusal); `agents --json` lists w/o a TTY; `logs <id>` streams the live TUI; **`attach <id>`** enters alt-screen + renders the session (pty); `stop <id>`→stopped. **`--teleport`** interactive-only (headless never starts). **`--environment`** takes only `ccpool_…`, **rejects** an `env_01…` cloud id. **Env taxonomy:** web→`env_01…` (`anthropic_cloud`/`ccr`, drives `--cloud`), self-hosted→`ccpool_…` (needs BYO pool). **`remote-control`** refuses the inference-only server token (needs interactive `auth login`). All 8 sub-checks MATCH. See knowledge/11 §3.0a + knowledge/14. |
| t33-purge | ✅ VERIFIED (2.1.337) | **`claude purge <path> -y`** deletes that project's transcripts (`<uuid>.jsonl` PRESENT→GONE); **`--dry-run` previews without deleting** (kept). `--all` for every project, `-i` per-item. Server data-lifecycle primitive. |
| t32-agent-select / t32b-forward-subagent | ✅ VERIFIED (2.1.337) | **`--agent <name>`** (with `--agents <json>`) runs the **main** session as that custom agent — its prompt steers output (token OCTOPUS77 obeyed; defined-but-not-selected control clean). **`--forward-subagent-text`**: the model delegated via Task and the subagent's text was forwarded into the parent stream carrying **`parent_tool_use_id`**. |
| t31-stream-event-flags / t31b-prompt-suggestions | ✅ VERIFIED / ⚠️ | **`--include-hook-events`** surfaces hook events as `system/hook_started`+`system/hook_response` (with hook_id/hook_name/hook_event/stdout/stderr). **`--replay-user-messages`** (+`--input-format stream-json`) echoes each stdin user msg back as a `type:user` line. **`--prompt-suggestions`** (t31b): accepted but emitted **no** `prompt_suggestion` message in headless single-turn `-p` (bare or `=true`) — likely SDK/interactive-only. |
| t30-init-reflects-flags | ✅ VERIFIED (2.1.337) | The `system/init` stream-json message **reflects flag effects turnlessly** (cheap verification instrument). Confirmed in one probe: **`--disable-slash-commands`** empties `slash_commands[]` (54→0); **`--add-dir`** adds to `additional_directories[]`; **`--disallowedTools Bash`** removes Bash from `tools[]`; **`--tools Read Grep`** narrows `tools[]` to exactly {Grep,Read}. Init also echoes agents/skills/plugins/model/permissionMode/memory_paths/sandbox_enabled/output_style. |
| t30-auto-mode-enforce | ⚠️ UNVERIFIED (honest) | Could not reproduce a headless `permission_denials` in `-p --permission-mode auto` (4 probes): prompt-named actions **cleared** soft blocks as designed (named `rm -rf`, named `~/.bashrc` append both ran), and risky **unnamed** asks (vague wipe; exfil secret.txt→webhook.site) were **refused by the model before any tool_use**, so the classifier had nothing to adjudicate. Ruleset is fully inspectable (t29) but live headless denial not pinned — model alignment masked it. On a server prefer `bypassPermissions`+`permissions.deny` (both enforce, verified). See `knowledge/06`. |
| t29-cli-commands | ✅ VERIFIED (2.1.337) | Turnless subcommands (no API). **`doctor`** reads cwd settings with no trust prompt (prints path/version/install). **`auto-mode config`** emits the **AI-judged `auto`-mode classifier** as JSON: `allow`(16) / `soft_deny`(72) / `hard_deny`(1: Data Exfiltration) / `environment`(21 tunable fields). `defaults`=baseline, `reset`=drop user `autoMode`, `critique`=AI feedback. **`accept-program`** (program-trust ledger) → "Nothing to accept." Full baseline saved to `knowledge/reference/auto-mode-defaults.2.1.337.json`. See `knowledge/06`. |
| t28-bare | ✅ VERIFIED (2.1.337) | **`--bare` never reads OAuth/keychain** — auth is strictly `ANTHROPIC_API_KEY`/`apiKeyHelper`. With OAuth-only creds (the battery's posture), `--bare` refuses: "Not logged in · Please run /login", **exit 1**. Confirms the documented minimal-mode auth drop on a real install. |
| t27-system-prompt | ✅ VERIFIED (2.1.337) | **`--system-prompt`** REPLACES the default prompt (planted directive "end with ZEBRA42" obeyed); **`--append-system-prompt`** ADDS to it (token GIRAFFE99 present, defaults intact). Control run (no flag) leaked neither token. Both steer output deterministically headless. |
| t26-session-persist | ✅ VERIFIED (2.1.337) | **`--session-id <uuid>`** → transcript written as `<projects>/<slug>/<uuid>.jsonl`. **`--no-session-persistence`** → that uuid's transcript **never written** (unresumable). **`--fork-session`** on resume → writes a **new** session id and **keeps the original** transcript. |
| t25-strict-mcp | ✅ VERIFIED (2.1.337) | **`--strict-mcp-config`** loads **only** `--mcp-config` servers (project `.mcp.json` dropped from init `mcp_servers[]`; without strict both load). Secondary: project **`.mcp.json` is the MCP location that loads headlessly** — a project `.claude/settings.json` `mcpServers` block does **not** load under `-p`. |
| t24-setting-sources | ✅ VERIFIED (2.1.337) | **Headless default loads all three setting sources** (user+project+local) — a project `deny:[Bash]` and local `deny:[Read]` both bite by default. **`--setting-sources`** gates each layer independently: `user` only → both tools work; `user,project` → Bash denied (project), Read works (local excluded). Keep `user` in on a server (OAuth token lives there). Detection via non-error `tool_result` content (model narration is unreliable). |
| t23-disallowed-tools | ✅ VERIFIED (2.1.337) | **`--disallowedTools Bash`** blocks Bash **even under `bypassPermissions`** (no Bash `tool_result` executed), while other built-ins (Read) stay usable. Completes the tool-gating matrix alongside `--tools` (allowlist) and `permissions.deny` (disable). |
| t19-worktree-isolation | ✅ VERIFIED (2.1.337) | Subagent `isolation:"worktree"` **creates a real git worktree** (`git worktree list` 1→2) at `<repo>/.claude/worktrees/agent-<id>/` on branch `worktree-agent-<id>`. The subagent's file write (`ZZWT19.txt`) landed **in the worktree, NOT the main tree** (`main_has_file=NO`) — parent checkout untouched. Worktree **persists when it has changes** (auto-cleaned only when unchanged). Safe fan-out for parallel/risky subagent edits; reap stale ones via `git worktree remove`. |
| t18-daemon-respawn | ✅ VERIFIED (2.1.337) | Background **daemon is on-demand/transient**: `daemon status`→`not running` until `--bg` auto-starts it; then shows `pid`/`version`/`uptime`/`origin: transient — started on-demand by claude --bg`. **State paths follow `CLAUDE_CONFIG_DIR`** (`<cfg>/daemon.json`, `<cfg>/daemon.log`; sockets `/tmp/cc-daemon-<uid>/<hash>/`) — each seat gets its own daemon+roster, no sharing. `claude respawn <id>`→`restarted <id>` (session stays in roster on current binary). `daemon stop --any`→clean `not running`. No installed service (help: "Service install is disabled in this version"). |
| t17-safe-restricted | ✅ VERIFIED (2.1.337) | **`--restricted`** (t17a): forces `permissionMode=default`, **refuses `bypassPermissions`** (exit 1 "bypassPermissions not supported in restricted mode"), drops Bash+WebFetch+Cron*/Monitor, **surfaces Glob/Grep**, ignores settings files so the settings-`env` OAuth token is dropped (**auth must be a process env var**), built-ins (20 skills/6 plugins) stay. **`--safe-mode`** (t17b): disables **user** customizations (custom skill 21→20, auto-memory path dropped) but keeps built-ins; `permissionMode` + auth still read from settings. **`--tools`** (t17c): **whole-set ALLOWLIST in all modes** — `--tools Read Write` (normal) → exactly {Read,Write}; `--restricted --tools Bash WebFetch` → exactly {Bash,WebFetch}. NOT additive — a serious gotcha. |
| drift:2.1.300→2.1.337 | ✅ REAL CATCH | First cross-version drift the detector flagged on actual releases: **`InstructionsLoaded` fired on a baseline `-p` turn in 2.1.300 (9 hooks) but not in 2.1.337 (8 hooks)**. A per-turn `InstructionsLoaded` hook silently stopped firing across the bump. Caught by `run-matrix.sh --only t02b` under each version + `version-delta.py`. Detail in `knowledge/CHANGES-BY-VERSION.md`. (Mechanism also hardened: `t08` was a version-stamp false positive, now normalized away.) |
| t16-io-flags | ✅ VERIFIED (2.1.337) | Headless I/O flag matrix. **t16a** `--json-schema`: conforming object lands in **both** `structured_output` (parsed) + `result` (string); bad JSON schema → exit 1 "not valid JSON". **t16b** `--max-budget-usd` below one turn's cost: first turn runs in full, then `subtype:error_max_budget_usd`, is_error:true, result:null, **exit 1**, cost **overshoots cap** (post-turn backstop, not pre-flight gate). **t16d** `--include-partial-messages` → `type:stream_event` lines appear (6). **t16e** `--fallback-model` accepted, primary (sonnet) used; trigger UNVERIFIED. **t16c/t16f** `--permission-prompts none` only denies ops that reach the prompt layer; **headless `default` mode is risk-aware**: `echo`→runs, `touch`/`rm`/`Write`→denied ("needs approval"=denied headless). ⇒ default alone blocks all mutations; use `--allowedTools`/`acceptEdits` to write. |
| t15-sdk-deep | ✅ VERIFIED (SDK 0.2.190 / CLI 2.1.337) | Deep SDK surface, 5/5 PASS. **t15a** in-process MCP tool (`@tool`+`create_sdk_mcp_server`) actually invoked by the model (callback ran, `SUM=2025`). **t15c** `ClaudeSDKClient` multi-turn carries context (codeword QUETZAL across 2 turns). **t15b** `can_use_tool` **NOT consulted for built-ins** in headless `-p` default mode — Bash auto-ran (`callback_saw=[]`); confirmed at CLI layer (`claude -p --permission-mode default` → `permission_denials:[]`). **t15e** `can_use_tool` **IS** consulted for an unlisted **MCP tool** and `PermissionResultDeny` blocked exec (`exec=0`). **t15d** a **`PreToolUse` hook deny** reliably blocks Bash headless (the recommended gate). Also: settings `permissions.defaultMode:bypassPermissions` **shadows `can_use_tool`**; SDK `hooks=` dict accepts only **10** of the 35 events. |
| t03-stream-json-in | MATCH | `--input-format stream-json` envelope confirmed: `{"type":"user","message":{"role":"user","content":[{"type":"text","text":"…"}]}}`, one JSON object per line on stdin, needs `--verbose`. |
| t04-managed-settings | RESOLVED | local managed file not honored because managed settings are **org-delivered** (Team admin console settings.json editor), not local-file, on this build. Live blob `{"channelsEnabled":true}`. (see #6) |
| t07-token-rotation | VERIFIED | fresh-process token read; swap picked up next turn; session survives swap; dead token = loud 401; detect→rotate→continue works; **prompt cache is ORG-scoped** (survives same-org rotation). (see #3) |
| t05-idle-compaction | RESOLVED (null on small session) | 70-min idle (past cache expiry): cold resume rebuilt **identically** with idleCompaction on vs off (`cache_creation` 8003 vs 8015, `cache_read` 12328 both) and `compact_boundary=no` BOTH. input_tokens 2 vs 4 = noise. → idle compaction has **no observable effect on a ~20K-token session**; it only inserts a boundary near the context threshold (like auto/manual compaction). On-variant warm turns (0/0) were 5h-limit-contaminated; cold comparison is the trustworthy part. Large-session firing still UNVERIFIED. Continuity held (GECKO42). |
| t06-cache-ttl | tier CONFIRMED (~1h); floor ≥70min | **Clean pass (quota OK):** all gaps 5/20/40/55/70/85 min `is_error:false`, `cache_read` ~18131→21997, **never drops**. Usage has `ephemeral_1h_input_tokens` ⇒ **~1h tier, NOT 5 min**. ⚠️ Gap labels are CUMULATIVE with a resume each step, and a cache read refreshes TTL, so the largest *single* interval here is only **20 min** → t06 proves **polling ≤20 min keeps a session warm indefinitely (sliding refresh)**, not a single-interval TTL. Earlier 55/70/85 zeros were **5h-limit rejections** ("resets 9pm America/New_York"), NOT TTL misses — confirmed warm once quota reset. **Single-interval floor comes from t05: a 70-min idle still cache_read=12328 ⇒ TTL ≥~70 min.** See t06b for the resolution. |
| t06b-ttl-ceiling | RESOLVED | Single idles **90 & 120 min** both WARM: `cache_read=12328`, `cache_creation≈9580`, `is_error:false`. ⇒ ~12.3K system+tools PREFIX persists ≥120 min, never cold-drops. |
| t06c-ttl-tail | ✅ RESOLVED (graded TTL) | Single idles **35/50/60 min**: `cache_read≈18131` + `cache_creation≈3777` (all `is_error:false`). Combined with t06/t06b ⇒ **graded multi-breakpoint expiry**: ≤20min full ~21.9K cached; by 35min a ~3.8K recent slice expired (5-min tier); at 60→70min a further ~5.8K conversation history expired (**1-hour tier = the operational TTL**); ~12.3K prefix persists ≥120min. **Headline: conversation context cached ~1h (≥83% still cached at 60min); prefix always warm; poll ≤20min → fully warm indefinitely.** |

**Bonus (from raw stream, all 2.1.337):** prompt cache has BOTH `ephemeral_5m` and `ephemeral_1h` tiers; sonnet-5-5 context window = 1,000,000; every result carries a `rate_limit_event` with live `five_hour`/`seven_day` utilization + `overageStatus` + epoch `resetsAt` (the usage-limit wire shape, captured passively).


## Rotation reference correction and local interactive evidence (2026-12-21)

The historical M6 finding was correct, but the example supervisor still contained its broken UTC-only regex.
The current [reference](../reference-configs/supervisor-pattern.md) now consumes structured stream-json epochs
through [rate_limit.py](../reference-configs/rate_limit.py), selects a fresh process's explicit credential
settings, and bounds retries when all seats are cooling down. `tests/test-rotation-reference.py` checks the
shipped Markdown code and helpers without invoking Claude or an API. This corrects the example; it is not a
new live-provider reproduction of every historical matrix row.

A separate [local interactive bundle](../reference-configs/local-rotation/) is derived from a macOS deployment
that completed real quota handoffs with conversation continuity and Telegram replies on 2026-12-20/21.
Its public tests use an isolated tmux server, fake CLI/poller and simulated HTTP quota. They cover ownership,
stop ordering, drafts, pending input IDs, selection/backoff and installer safety. The packaging is sanitized;
private accounts, transcript snapshots and provider credentials are not published. Linux/macOS offline CI
is configured separately in `rotation-tests.yml`; successful offline CI is not live CLI/version verification.
