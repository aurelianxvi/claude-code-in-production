# Model selection, 1M context & usage limits

Source: code.claude.com/docs/en/model-config (fetched 2026-12-04). Model-in-JSON output VERIFIED (test 1 reported
`claude-sonnet-5-5`, `contextWindow: 1000000`). Limit-parse regex read from the live server.

## Aliases

| Alias | Resolves to |
| :- | :- |
| `opus` / `best` | latest Opus (complex reasoning) |
| `sonnet` | latest Sonnet (daily coding) |
| `haiku` | fast/cheap (also serves background tasks) |
| `fable` | Fable (hardest / longest-running) |
| `opusplan` | Opus in plan mode, Sonnet for execution |
| `default` | account runtime default |

Aliases resolve differently per provider (e.g. `sonnet` = Sonnet 5.5 on Anthropic API, 4.5 on Bedrock). On a local workstation
`opus` resolves to `claude-opus-5-5` and `sonnet` to `claude-sonnet-5-5` (seen in test output).

## Pin a full model id (do this for reproducible server runs)

```bash
claude --model claude-opus-5-5          # aliases drift over time; a full id doesn't
```
a reference deployment reads the model from a per-seat `model` file and passes `--model <that>` (default `claude-opus-5-5`).

### Model setting priority (highest first)
1. `/model <x>` mid-session 2. `--model <x>` at start 3. `ANTHROPIC_MODEL` 4. `model` in settings
5. `ANTHROPIC_DEFAULT_MODEL` (default for new sessions).

Also: `ANTHROPIC_DEFAULT_OPUS_MODEL` / `_SONNET_MODEL` / `_HAIKU_MODEL` / `_FABLE_MODEL` pin what each alias resolves to.

## 1M context — `[1m]`

Append `[1m]` to the alias: `opus[1m]`, `sonnet[1m]`, `opusplan[1m]`. A settings file might use `"model": "opus[1m]"`.

- **Default 1M (no suffix needed):** Fable, Sonnet 5+, Haiku 5.5, Opus 4.7+. (So on current models `opus[1m]` is a
  no-op — opus already = Opus 4.7+ with 1M.)
- **Suffix required:** only older Opus 4.6 / Sonnet 4.6 reach 1M via `[1m]`.
- Test 1 showed `contextWindow: 1000000` on `claude-sonnet-5-5` without any suffix — consistent with the above.

## Fallback chains (availability-based) — use on a server

Covers overloaded / unavailable models / non-retryable server errors (NOT auth, billing, rate-limit, size):

```bash
claude --fallback-model sonnet,haiku          # tried in order; max 3 after dedupe
```
or persist:
```json
{ "fallbackModel": ["claude-opus-5-5", "claude-sonnet-5-5"] }
```
- `--fallback-model` flag overrides the `fallbackModel` setting.
- The switch lasts only the current turn; next message tries the primary first.
- The primary model is re-tried at the start of each turn (per `--help`).

### Content-based automatic fallback (separate mechanism)
Safety classifiers can re-run a flagged request on a fallback model and the session then stays there; `/model` to
return. Control with `switchModelsOnFlag` (a local workstation sets `false`). Not relevant to a bypass-mode automation box
beyond knowing the model can silently change on a flag unless `switchModelsOnFlag:false`.

## Usage / weekly limits (the stall we must survive)

A usage-limit hit is **not a crash**: the `-p` run returns an error result whose text names the reset time.

### What a real limit looks like (NOW TESTED on an exhausted token, 2026-12-04)
A disposable workspace-standard token was burned to completion with concurrent `claude -p` opus runs. At exhaustion,
every invocation (text, `json`, `stream-json`, and `--debug`) returned the **identical** notice, verbatim:

```
You've hit your 5-hour limit · resets 2:40pm (America/New_York)
```

- **Exit code `1`.** `--output-format json`/`stream-json`: `is_error:true`, `subtype:"success"`,
  `api_error_status:429`, `api_error_type:"rate_limit_error"`, `api_error:"usage_limit_reached"`,
  `api_error_origin:"first_party"`, `terminal_reason:"api_error"`.
- **`stream-json` event order:** `system/init` → **`rate_limit_event`** → `assistant` → `result`. The
  `rate_limit_event` carries the machine-readable truth:
  ```json
  {"type":"rate_limit_event","rate_limit_info":{
     "status":"rejected","rateLimitType":"five_hour","resetsAt":1796413200,
     "overageStatus":"rejected","isUsingOverage":false,
     "unifiedWindows":{
        "five_hour":{"utilization":1.47,"resetsAt":1796413200,"status":"rejected","surpassedThreshold":1},
        "seven_day":{"utilization":0.15,"resetsAt":1796414400,"status":"allowed"}}}}
  ```
  `resetsAt` is a **Unix epoch** (1796413200 = 2026-12-04 19:40 UTC = 2:40pm America/New_York). In normal operation
  the same event appears with `status:"allowed"` and `utilization` below 1.
- No `Retry-After` header is exposed by the CLI; `--debug` prints only the notice line.
- Raw captures: `tests/limit/` (`atlimit-stream.jsonl`, `at-limit-result.json`, `atlimit-debug.log`).

### Detect + parse the reset — USE THE EPOCH, NOT THE PROSE
A common usage-limit parser regex expected a `(UTC)` suffix and **does not match the real notice** (see 02- and MATRIX M6):
```python
# BROKEN against the real wording — requires literal (UTC), the notice says (America/New_York):
LIMIT_RE = re.compile(r"hit your [^\n]*limit[^\n]*?resets\s+(\d{1,2})(?::(\d{2}))?\s*([ap]m)\s*\(UTC\)", re.I)
```
Robust detection: read `--output-format stream-json`, take `rate_limit_info.resetsAt` (and the per-window
`unifiedWindows.{five_hour,seven_day}.resetsAt`) directly — an epoch, no timezone parsing, no locale guesswork. Treat
the run as limited when `is_error` and `api_error_status==429`/`api_error=="usage_limit_reached"`, or when any
`rate_limit_event`/window `status` is `"rejected"`/`"blocked"`. Only if you must parse the prose, accept any
`([A-Za-z_/]+)` timezone token, not just `UTC`.

### Survive it
- On a limit stop: **put the work back, don't drop it**, then `sleep until reset + ~120s` and retry the same items
  (the always-on supervisor does exactly this: `wait = limit_reset + 120 - now`).
- Long jobs resume mid-task: a reference deployment re-runs with a RESUME note so Claude reads its RUNLOG and continues
  from the last `END`, never redoing finished steps, and keeps counting against the original budget (bounded resumes,
  `MAX_RESUMES = 3`).
- **Rotate instead of wait** when you have spare seats: switch `CLAUDE_CODE_OAUTH_TOKEN` / `CLAUDE_CONFIG_DIR` to the
  next account and retry now (see 02-). Weekly limits are per-account, so a different account's token keeps working.

### Prevention
- Keep a token pool sized to your throughput; don't run one account into its weekly cap with no fallback seat.
- Watch the run journal (`session-runs.jsonl`) — it records `limit_reset` per run so a watchdog sees limit stalls.

> Note: `[1m]` / Fable / some 1M options can draw on usage credits rather than plan limits; a credit exhaustion
> surfaces like an auth/billing error, not a "resets at …" limit, so handle both.
