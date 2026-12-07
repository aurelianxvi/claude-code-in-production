# 12 — Headless I/O & control surface (DRAFT, not yet in INDEX)

Scope: driving `claude -p` robustly from a program — the stream-json output schema, the stream-json input side, the
control flags that matter for an unattended loop, and exit codes per outcome.
Claude Code 2.1.336 on a local workstation; docs fetched 2026-12-04. Extends 04- (JSON basics, resume) and 08- (limits); does not
repeat them except where a correction is needed.

## 0. Tag legend

| Tag | Meaning |
| :- | :- |
| `[DOC:<page>]` | Official docs. `<page>` is the full URL in §10. Quoted or closely paraphrased. |
| `[CAPTURED <file>]` | Raw output in this repo (paths relative to the repo root). Authoritative for shape. |
| `[HELP]` | `claude --help` output on 2.1.336 (read-only). |
| `[MATRIX Xn]` | Row in `tests/MATRIX.md`, recorded by an earlier hands-on run. The raw capture is NOT in this tree, so treat as recorded-not-re-inspected. |
| `[UNKNOWN]` | Not established by docs, help, or captures. Needs a live check (§9). |

Cost policy: cost-valued fields (`total_cost_usd`, `modelUsage[*].costUSD`) are documented by NAME only. No values are
recorded here, per the standing no-cost-figures rule.

## 1. Bottom line

1. The result object's `subtype` is NOT a failure signal. A usage-limit run returned `subtype:"success"` together with
   `is_error:true` [CAPTURED tests/limit/at-limit-result.json]. Gate on `is_error`, `api_error_status`, `api_error`,
   and `terminal_reason`, never on `subtype` alone.
2. Limit state is machine-readable in the stream: a `rate_limit_event` whose `rate_limit_info.status` is `"rejected"`
   and whose `resetsAt` is a Unix epoch [CAPTURED tests/limit/atlimit-stream.jsonl]. Do not parse the prose.
3. `rate_limit_event` appears on HEALTHY runs too (`status:"allowed"`) [CAPTURED tests/limit/normal-stream.jsonl].
   Its presence is not a limit signal.
4. In stream-json a run can emit more than one `result` message (background work starts another turn). Read every
   `result` by `type`, not "the last line" [DOC:headless].
5. Exit codes are coarse: `1` covers usage limit, auth failure, bad flag, bad model, max-turns. Discriminate by the
   result JSON, not the exit code [MATRIX A2/A6/H9/H10; CAPTURED tests/limit/README.md].

## 2. Output formats and the stream-json event types

`--output-format {text|json|stream-json}` [HELP]. `stream-json` is newline-delimited JSON objects, one event per line
[DOC:headless]. `--verbose` is paired with stream-json in every doc example [DOC:headless], and KB 04 says it is
required [UNKNOWN: not stated in any doc text read; test it].

### 2.1 Event types observed vs documented

| `type` (`subtype`) | Observed in captures? | Documented? | Notes |
| :- | :- | :- | :- |
| `system` / `init` | YES (both captures) | YES [DOC:headless "Read session metadata"] | First event unless startup events precede it. |
| `system` / `api_retry` | NO | YES [DOC:headless "Handle API retries"] | Emitted before each retry of a retryable API error. Fields in 4.3. |
| `system` / `plugin_install` | NO | YES [DOC:headless] | Only with `CLAUDE_CODE_SYNC_PLUGIN_INSTALL`. |
| `system` / `permission_denied` | NO | YES [DOC:headless "Turn off permission prompts"] | Only with `--permission-prompts none` denials. |
| `system` / `compact_boundary` | NO | YES (Python form) [DOC:streaming-output] | Marks history compaction. |
| `system` / `hook_started`, `hook_progress`, `hook_response` | NO | YES [DOC:typescript, headless] | Hook lifecycle; see 5.4. |
| `system` / `control_request_progress`, `model_refusal_fallback`, `model_refusal_no_fallback`, `worker_shutting_down`, `session_writes_lost` | NO | Subtype names only [DOC:typescript] | Unknown field sets. |
| `assistant` | YES | YES | One event per completed content block; shares `message.id` across blocks of one API message [DOC:streaming-output]. Limit case carries `error` and `api_error_*` (4.4). |
| `user` | NO (no tool use in captures) | YES [DOC:headless "Follow subagent messages"] | Tool results; subagent/forked-skill prompts. Carries `parent_tool_use_id`. |
| `stream_event` | NO (no partial-messages capture) | YES [DOC:streaming-output] | Only with `--include-partial-messages`. Raw API events: `message_start`, `content_block_start`, `content_block_delta` (`text_delta`, `input_json_delta`), `content_block_stop`, `message_delta`, `message_stop`. Main session only. |
| `rate_limit_event` | YES (both captures) | In SDK union [DOC:typescript SDKRateLimitEvent] | Schema in 4.2. Not a headless-doc entry; the field list comes from captures. |
| `result` | YES | YES [DOC:typescript SDKResultMessage] | Schema in 3. |
| `prompt_suggestion` | NO | YES [HELP `--prompt-suggestions`; DOC:typescript] | Only with `--prompt-suggestions`. |

The SDK union is an open set. Its full member list is in 3.5. Rule for a robust parser: dispatch on `type`, and ignore any
unrecognized `type` or `subtype` [DOC:typescript "It is an open set, so ignore values you don't recognize"; applies to
capabilities, adopted here for all types].

### 2.1a `system/init` field set (✅ VERIFIED 2.1.337, captured from a live `-p` run)

The full key set of the `system/init` event on this build (30 keys):

```
additional_directories  agents  analytics_disabled  apiKeySource  capabilities
claude_code_version  cwd  fast_mode_disabled_reason  fast_mode_state  mcp_servers
memory_paths  messaging_socket_path  model  original_cwd  output_style
per_turn_effort_active  permissionMode  plugins  product_feedback_disabled
sandbox_enabled  served_by_anthropic  session_id  skills  slash_commands
subtype  terminal_slash_commands  tools  type  ultrathink_available
ultrathink_typed_raises  uuid  view_mode  written_at
```

Server-useful ones to gate on: `mcp_servers` (array of `{name,status,source}` — gate on `status`, see
`07`), `plugins`, `agents`, `skills`, `slash_commands`, `tools` (includes `mcp__<srv>__<tool>` entries),
`model`, `apiKeySource`, `permissionMode`, `sandbox_enabled`, `served_by_anthropic`, `memory_paths`
(which CLAUDE.md files were loaded). `mcp_server_errors` is **absent/null unless present** — do not rely on it.

### 2.2 Observed event order (captures)

- Healthy run [CAPTURED tests/limit/normal-stream.jsonl]: `system/init` -> `assistant` -> `rate_limit_event` (allowed) -> `result`.
- Usage-limit run [CAPTURED tests/limit/atlimit-stream.jsonl]: `system/init` -> `rate_limit_event` (rejected) -> `assistant` (synthetic) -> `result`.
- No `api_retry` event preceded the usage-limit result [CAPTURED tests/limit/atlimit-stream.jsonl]. A usage-limit
  rejection is final and is not retried, so an `api_retry` on that path should not be assumed.
- Captured multi-turn run [CAPTURED tests/ctx/turn1.json, resume1.json]: `num_turns` was 2 on turn 1 (a tool-free
  reasoning turn plus the answer) and 1 on the resumed turn. Same `session_id` across turn 1 and resume.

## 3. The `result` object, field by field

Captured keys are the union of `tests/limit/normal-stream.jsonl` (healthy), `tests/limit/atlimit-stream.jsonl` and
`tests/limit/at-limit-result.json` (limit), `tests/ctx/*.json`. Types are from [DOC:typescript SDKResultMessage] unless noted.

### 3.1 Top-level keys

| Field | Type | Captured | Meaning / robust-loop use |
| :- | :- | :- | :- |
| `type` | `"result"` | YES | Find results by this. |
| `subtype` | string | YES | `"success"` on both success AND the usage-limit failure. Success arm: `success`. Error arm: `error_max_turns`, `error_during_execution`, `error_max_budget_usd`, `error_max_structured_output_retries` [DOC]. [MATRIX H10] confirmed `error_max_turns` with `is_error:true`. |
| `is_error` | bool | YES | THE failure flag. `true` on usage-limit, auth failure, bad model, max-turns [CAPTURED; MATRIX A2/H9/H10]. |
| `result` | string | YES | Final assistant text (success arm). On the usage-limit run it holds the verbatim notice text [CAPTURED]. Do not parse it for reset time. |
| `session_id` | uuid string | YES | Persist for `--resume`. Same across resumes [CAPTURED tests/ctx]. |
| `uuid` | uuid | YES | Per-message id. |
| `stop_reason` | string or null | YES | `end_turn` (healthy), `stop_sequence` (synthetic limit message) [CAPTURED]. `"tool_deferred"` for PreToolUse deferral [DOC]. |
| `terminal_reason` | string | YES | Why the loop ended. Documented values: `completed`, `max_turns`, `tool_deferred`, `aborted_streaming`, `aborted_tools`, `hook_stopped`, `stop_hook_prevented`, `background_requested`, `blocking_limit`, `rapid_refill_breaker`, `prompt_too_long`, `image_error`, `model_error`, `api_error`, `malformed_tool_use_exhausted`, `budget_exhausted`, `structured_output_retry_exhausted`, `tool_deferred_unavailable`, `turn_setup_failed` [DOC]. Captured: `completed`, `api_error`. |
| `api_error_status` | int or null | YES | HTTP status of the terminating API error. `429` on limit [CAPTURED], `401` on bad key [MATRIX A2], `404` on bad model [MATRIX H9]. Always present; `null` on success. |
| `api_error_type` | string | YES (limit) | `rate_limit_error` [CAPTURED]. Auth-failure value is `[UNKNOWN]` (KB 04 says `authentication_error`; not seen in captures). |
| `api_error_origin` | string | YES (limit) | `first_party` [CAPTURED]. |
| `api_error` | string | YES (limit) | `usage_limit_reached` [CAPTURED]. Full enum `[UNKNOWN]`. |
| `result_index` | int | YES | Delivery position, counting from 0 [DOC]. |
| `num_turns` | int | YES | Agentic turns in this result. `0` for a result blocked by a UserPromptSubmit hook [DOC]. |
| `duration_ms` / `duration_api_ms` | int | YES | Wall / API time. Limit run: `duration_api_ms` 0 [CAPTURED]. |
| `ttft_ms`, `ttft_stream_ms`, `time_to_request_ms`, `first_content_frame_ms`, `request_sent_wall_ms`, `first_stream_post_*`, `first_text_post_*` | int | Some | Latency instrumentation [DOC lists; purpose not documented]. Not needed for control. |
| `usage` | object | YES | Main agent loop only; excludes subagent and auxiliary model calls; per-turn in streaming-input sessions [DOC]. Keys: `input_tokens`, `cache_creation_input_tokens`, `cache_read_input_tokens`, `output_tokens` (the four you asked for), plus `output_tokens_details.thinking_tokens`, `server_tool_use`, `service_tier`, `cache_creation{ephemeral_5m/1h}`, `inference_geo`, `iterations[]`, `speed`, `fallback_credit` [CAPTURED]. |
| `modelUsage` | map model -> object | YES | Per-model totals for every model call including subagents and compaction [DOC]. Per-model keys: `inputTokens`, `outputTokens`, `cacheReadInputTokens`, `cacheCreationInputTokens`, `webSearchRequests`, `costUSD`(value not recorded), `contextWindow` (1000000 on opus-5-5 [CAPTURED]), `maxOutputTokens`, `thinkingTokens`, `canonicalModel`, `provider` (`firstParty`), `costBasis` (`list`) [CAPTURED]. |
| `total_cost_usd` | number | YES | Cumulative client-side estimate, not a bill [DOC:headless, cost-tracking]. Name only; see §0. |
| `permission_denials` | array | YES (empty) | Each `{tool_name, tool_use_id, tool_input}` [DOC]. Best-effort list of ATTEMPTED calls only [MATRIX M4]. Authoritative per DOC, but empty does not mean nothing was blocked. |
| `structured_output` | any | Doc + MATRIX H11 | Present only when `--json-schema` validated [DOC:headless; MATRIX H11]. Absent when the run ended without valid output [DOC]. |
| `queued_turn_count` | int | YES | Messages still queued. |
| `deferred_tool_use` | object | Doc only | Set when a PreToolUse hook defers a call [DOC]. |
| `subagent_stats` | object | YES | Counts `spawned`, `completed`, `failed`, `killed`, `refused` (depth/concurrency/budget), `by_type` [CAPTURED]. Undocumented in the TS type; treat as informational. |
| `safety_stops` | int | YES | Captured; not in the TS type; purpose not documented [UNKNOWN]. |
| `fast_mode_state`, `fast_mode_disabled_reason` | string | YES | `off` / `sdk_opt_in_required` in both captures [CAPTURED]. |
| `model_usage_since_last_result` | map | YES (stream only) | Captured on stream-json results only; not in TS type [CAPTURED]. |
| `written_at` | ISO time | YES (stream only) | Captured on every stream event; not in docs [CAPTURED]. |
| `errors` | string[] | Doc (error arm) | Error-arm only: `error_max_turns`, `error_during_execution`, etc. [DOC]. |
| `startup_failure_reason` | enum | Doc (error arm) | Error arm only [DOC]. Values not listed in docs read. |
| `credential_expires_at` | ISO time | Doc | [DOC]. Useful for pre-expiry rotation. |
| `origin` | object | Doc | [DOC]. |

### 3.2 `usage` vs `modelUsage` on a RESUMED run (correction to naive summing)

Captured resume: `modelUsage` on the resumed result reported the conversation's cumulative totals, not the turn's
own usage (the turn-only numbers are in top-level `usage`) [CAPTURED tests/ctx/resume1.json vs turn1.json].
Docs say the same for `total_cost_usd` and `modelUsage` on `--continue`/`--resume`: the run "reports the
conversation's whole total, earlier runs' spend included" [DOC:headless].
**Rule:** for per-turn accounting read `usage`; for conversation totals read `modelUsage` from the latest result.
Never sum `modelUsage` across resumed turns.

### 3.3 Limit-run signature (all must agree to call it a limit)

`is_error:true` AND `api_error_status:429` AND `api_error:"usage_limit_reached"` AND `terminal_reason:"api_error"`
[CAPTURED at-limit-result.json] plus an earlier `rate_limit_event` with `rate_limit_info.status:"rejected"` in stream mode [CAPTURED].
The two "status" words differ: `rate_limit_info.status` is `allowed` or `rejected`; `api_error_status` is an HTTP-style number.

### 3.4 Subtype vs error: the usage-limit run

`subtype:"success"` with `is_error:true` is what the CLI returned for a 5-hour-limit stop [CAPTURED]. The error arm in
the TS type is used for max-turns, budget, and execution errors [DOC]. Those are distinguished by `subtype` only where
they appear; the limit case is not. This is why §1.1 says not to trust `subtype` alone.

### 3.5 Full SDK message union (for an exhaustive dispatch table)

[DOC:typescript SDKMessage] members: SDKAssistantMessage, SDKUserMessage, SDKUserMessageReplay, SDKResultMessage,
SDKSystemMessage, SDKPartialAssistantMessage, SDKCompactBoundaryMessage, SDKStatusMessage,
SDKLocalCommandOutputMessage, SDKHookStartedMessage, SDKHookProgressMessage, SDKHookResponseMessage,
SDKPluginInstallMessage, SDKToolProgressMessage, SDKAuthStatusMessage, SDKTaskNotificationMessage,
SDKTaskStartedMessage, SDKTaskProgressMessage, SDKTaskUpdatedMessage, SDKBackgroundTasksChangedMessage,
SDKThinkingTokensMessage, SDKSessionStateChangedMessage, SDKWorkerShuttingDownMessage, SDKCommandsChangedMessage,
SDKNotificationMessage, SDKFilesPersistedEvent, SDKToolUseSummaryMessage, SDKMemoryRecallMessage,
SDKRateLimitEvent, SDKElicitationCompleteMessage, SDKPermissionDeniedMessage, SDKPromptSuggestionMessage,
SDKAPIRetryMessage, SDKControlRequestProgressMessage, SDKModelRefusalFallbackMessage,
SDKModelRefusalNoFallbackMessage, SDKMirrorErrorMessage, SDKInformationalMessage, SDKSessionWritesLostMessage,
SDKConversationResetMessage.
The wire `type`/`subtype` strings are documented for only some; see the table in §2.1. Map the rest from the TS type when needed [UNKNOWN wire names].

## 4. Rate-limit and retry events

### 4.1 `rate_limit_event` (CAPTURED both)

```
{"type":"rate_limit_event",
 "rate_limit_info":{"status":"rejected"|"allowed",
   "resetsAt":<unix epoch seconds>,"rateLimitType":"five_hour",
   "overageStatus":"rejected","overageDisabledReason":"org_level_disabled","isUsingOverage":false,
   "unifiedWindows":{
     "five_hour":{"utilization":<0..>,"resetsAt":<epoch>,"status":"allowed"|"rejected","surpassedThreshold":1},
     "seven_day":{"utilization":<0..>,"resetsAt":<epoch>,"status":"allowed"}}},
 "uuid":"...","session_id":"...","written_at":"..."}
```
- `surpassedThreshold` appears only on the rejected window [CAPTURED].
- `resetsAt` is epoch seconds for the window that is limiting [CAPTURED; KB 08 converts 1796413200 to 19:40 UTC].
- `rateLimitType` seen: `five_hour` [CAPTURED]. Other values and whether `seven_day` ever becomes the limiting type: `[UNKNOWN]`.
- Documented only as an SDK union member [DOC:typescript]. The field list above is from captures; the docs do not define it.

### 4.2 `system/api_retry` [DOC:headless "Handle API retries"]

| Field | Type | Meaning |
| :- | :- | :- |
| `attempt` | int | Current attempt, from 1. |
| `max_retries` | int | Total retries for this failure cause. |
| `retry_delay_ms` | int | Wait before next attempt. |
| `error_status` | int or null | HTTP status, or null if no response. |
| `no_response` | object, optional | `waited_ms`, `retry_wait_ms` (v2.1.261+). |
| `error` | string | `authentication_failed`, `oauth_org_not_allowed`, `account_on_hold`, `billing_error`, `rate_limit`, `overloaded`, `invalid_request`, `model_not_found`, `server_error`, `max_output_tokens`, `cloud_credential_error`, `unknown`. |

Note: for `apiKeyHelper` 401/403, the first two retries are silent (v2.1.246+) and the event starts at the third [DOC].
[MATRIX M2] recorded that a helper returning a bad key produces repeated `api_retry` `authentication_failed` events and
keeps looping, so a stall shows up as retry events, not a result. Watch for that in the loop watchdog.

### 4.3 Limit-specific: what a supervisor sees

Stream-mode usage limit = `rate_limit_event(rejected)` -> `assistant` (text is the notice, `error:"rate_limit"`,
`api_error:"usage_limit_reached"`, `api_error_params.plan_limit_line`) -> `result` (is_error true). Exit 1.
The `assistant` event also carries `api_error_params.rate_limit_info`, which repeats the window data [CAPTURED].

Wording: the captured notice is `You've hit your 5-hour limit · resets 2:40pm (America/New_York)` [CAPTURED].
The docs error table lists other wordings: `You've hit your session limit`, `You've hit your weekly limit`,
`You've hit your Opus limit`, `Usage limit reached · wrapping up`, `Server is temporarily limiting requests`,
`Request rejected (429)` [DOC:errors]. Different 429s exist. Match on `api_error`/`rate_limit_info`, never on prose.

## 5. Input side

### 5.1 `--input-format stream-json`

- Realtime streaming input, one JSON object per line [HELP; DOC:cli-reference]. Stdin must be newline-delimited; a
  stream with more than 256M characters and no newline fails with `Error: stream-json input carried over 256M characters with no newline` [DOC:errors].
- User-message envelope, as shown for the SDK: `{"type":"user","message":{"role":"user","content":"..."},"parent_tool_use_id":null}`
  [DOC:streaming-vs-single-mode]. Content can be a string or an array of blocks (text, image with base64 source) [DOC].
- Whether the CLI stdin accepts this exact envelope with no extra keys (`session_id`, `uuid`): `[UNKNOWN]`. Live test needed (§9).
- How the stream ends: closing stdin ends the session [DOC: "wait ... for the next message ... or the chat closes"; the
  CLI-level equivalent is `[UNKNOWN]`]. Interrupt for the CLI is SIGINT [DOC:headless], not a stdin message.
- Messages sent mid-tool-call reach Claude after those calls finish, and are answered in the same response or start a
  new turn [DOC:streaming-vs-single-mode].
- `--max-turns` with stream-json input: a message still queued when the limit ends a turn stays queued and starts a
  new turn with its own limit [HELP; DOC:cli-reference].

### 5.2 `--replay-user-messages`

Re-emits user messages from stdin to stdout for acknowledgment. Requires both stream-json formats [HELP]. Exact emitted
shape: `[UNKNOWN]`.

### 5.3 `--include-partial-messages`

Adds `stream_event` lines with raw API deltas. Requires `--print` and `--output-format stream-json` [HELP; DOC:streaming-output].
Accumulate `text_delta` yourself [DOC]. Known: a cut stream can lack `content_block_stop` and `message_delta`; treat an
open tool-call block at `message_stop` as incomplete input [DOC:streaming-output, v2.1.290 note].
Partial mode is NOT needed for control; use it only for live UI. ✅ VERIFIED t16d (2.1.337): with
`--output-format stream-json --verbose --include-partial-messages`, the stream carried **`"type":"stream_event"`**
lines (6 on a one-word reply) alongside the normal typed events; absent the flag they don't appear.

### 5.4 `--include-hook-events` (stream-json only) [HELP]

- Emits `hook_started`, `hook_progress`, `hook_response` [DOC:typescript].
- `SessionStart` and `Setup` events are always emitted, no flag needed [DOC:cli-reference].
- `Notification`, `SessionEnd`, `PreCompact`, `PostCompact` never produce `hook_started`. They can produce `hook_progress`
  (command hook output over one second) and `hook_response` (background hook finishes) [DOC:cli-reference].
- Inference (untested): a slow hook should appear here before the result, so this is the first place to look for a stall.

### 5.5 `--forward-subagent-text` (with `--print` and stream-json) [HELP; DOC:headless]

Forwards subagent text and thinking blocks as `assistant`/`user` messages with `parent_tool_use_id` set. Without it,
foreground subagent text and thinking are omitted. Subagent messages carry `parent_tool_use_id` (the Agent/Skill
tool_use id); top-level messages carry `null` [DOC:headless]. Min versions by nesting/skill type: 2.1.86, 2.1.265, 2.1.275, 2.1.287 [DOC:headless].

## 6. Control flags that matter for an unattended loop

| Flag | What it does | Verdict for a robust loop | Tag |
| :- | :- | :- | :- |
| `--output-format stream-json --verbose` | Full event stream | Use for the supervisor. Dispatch by `type`. | [DOC:headless] [HELP] |
| `--output-format json` | Single final result object | Simpler; loses intermediate events and any results after the first background turn (it prints the LAST turn's result) [DOC:headless]. | [DOC:headless] |
| `--json-schema '<schema>'` | Validated output | ✅ VERIFIED t16a (2.1.337): with `--output-format json` the conforming object appears in **both** `structured_output` (parsed object) **and** `result` (the same JSON as a string) — read `structured_output`. Malformed-JSON schema → `Error: --json-schema is not valid JSON: JSON Parse error …`, **exit 1** (note: the message says "not valid JSON", distinct from the docs' "not a valid JSON Schema" — different error for malformed vs. schema-invalid). | ✅ VERIFIED 2.1.337 (t16a) |
| `--max-budget-usd <n>` | Stops the run at the client-side spend estimate; subagent spend counts; overshoot possible | ✅ VERIFIED t16b (2.1.337): a cap below one turn's cost still **runs the first turn in full** then stops — subtype **`error_max_budget_usd`**, `is_error:true`, `result:null`, `num_turns:1`, **exit 1**, and `total_cost_usd` **overshot the cap by ~380,000×** (spent the turn's real cost). ⇒ budget is a post-turn backstop, **not** a pre-flight gate; the first turn is never prevented. Use with headroom. | ✅ VERIFIED 2.1.337 (t16b) |
| `--max-turns <n>` | Caps agentic turns | Produces `subtype:"error_max_turns"`, `is_error:true`, exit 1 [MATRIX H10]. Treat as a bounded-resume trigger, not a crash. | [HELP] [MATRIX H10] |
| `--fallback-model a,b` | Tries listed models when primary is overloaded/unavailable | ✅ accepted t16e (2.1.337): `--model sonnet --fallback-model haiku` ran fine on the **primary** (`modelUsage` = `claude-sonnet-5-5`), `is_error:false`. The fallback *trigger* needs a busy/unavailable primary — [UNVERIFIED] (can't force headless). Per turn; primary retried next turn [HELP]. Does not cover limits or auth [KB 08]. | [HELP] + accepted t16e |
| `--effort <level>` | Per-session effort | Choices in help: `low`, `medium`, `high`, `xhigh`, `max`. Docs add `ultracode` (needs v2.1.203+) [HELP] [DOC:cli-reference]. | [HELP] [DOC:cli-reference] |
| `--permission-mode dontAsk` | Denies anything that would prompt; read-only and allow-listed calls still run | The safest unattended baseline with a pre-built allow list [DOC:headless]. | [DOC:headless] |
| `--permission-prompts none` | Nobody answers prompts; they are denied; Claude is told not to retry | ✅ VERIFIED t16c (2.1.337): it only denies ops that **reach the prompt layer**. A side-effect-free `Bash: echo` auto-runs under `none` **and** `host` identically (`denials=0`) — it never prompts. Mutating ops are denied either way (by the mode; see §6a). So `none` is the right unattended default, but understand it's not what gates built-ins — the permission *mode* is. Requires v2.1.259+. Denials appear in `permission_denials`. | ✅ VERIFIED 2.1.337 (t16c) |
| `--allowedTools` | Pre-approve listed tools | `Bash(git diff *)`-style rules; space before `*` matters [DOC:headless]. | [DOC:headless] |
| `--no-session-persistence` | Nothing saved, nothing resumable | Wrong for a supervisor that resumes (KB 04). | [HELP] |
| `--bare` | Skips hooks, skills, MCP autodiscovery, CLAUDE.md, auto-memory; anthropic auth is API key or apiKeyHelper only | Not for subscription/OAuth server sessions [DOC:headless] [HELP] (KB 04 agrees). | [DOC:headless] [HELP] |
| `--strict-mcp-config` + `--mcp-config` | Only the listed MCP servers | Pair with a `system/init` check on **`mcp_servers[].status != "connected"`** (✅ VERIFIED t08 — `mcp_server_errors` is `null` even when a server fails, and a failed server does NOT fail the run, so the old "fail CI on non-empty errors" gate never trips). | ✅ VERIFIED 2.1.337 (t08) |
| `--input-format stream-json` | Realtime input | Only if the loop must inject messages while running. Envelope in 5.1 needs live proof. | [HELP] [UNKNOWN] |
| `--fork-session` / `--session-id <uuid>` | Branch / choose id | `--session-id` lets the supervisor pick the id up front [DOC:headless]. | [DOC:headless] |

Background work (affects every `-p` loop):
- A `-p` run stays open for background commands, subagents, Monitor watches, and self-paced `/loop` wakeups [DOC:headless].
- Default cap: stops work after 10 minutes of continuous idle waiting and DROPS THE PARTIAL RESULT. Set
  `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS` (`0` = no cap) [DOC:headless]. KB 04 correctly documents the variable.
- A `/loop` wakeup keeps a text-prompt run alive past the cap until the loop ends [DOC:headless]. Avoid `/loop` in a
  supervised prompt, or account for it in the watchdog.

Signals:
- SIGTERM -> exit 143, in-progress turn left unfinished, no result recorded; Bash process trees killed; `SessionEnd` hooks run [DOC:headless].
- SIGINT -> ends the turn cleanly [DOC:headless]. Exit code `[UNKNOWN]`.
- On resume after an interrupted turn, the next prompt drives; to continue the interrupted turn set `CLAUDE_CODE_RESUME_INTERRUPTED_TURN=1` [DOC:headless].

## 6a. Headless `default` mode is RISK-AWARE, not blanket-allow (✅ VERIFIED t16f, 2.1.337)

A common misread is "headless `-p` default mode runs everything / nothing." Neither. Under
`--permission-mode default` with no allow-list, no bypass, nobody to answer prompts, the mode **classifies each call
by side-effect** and only auto-allows the harmless ones:

| Call | Headless `default` outcome | `permission_denials` |
| :- | :- | :- |
| `Bash: echo …` (read-only / no side effect) | **runs** | 0 |
| `Bash: touch <file>` (creates a file) | **denied** — "needs approval … creates a file" | 1 |
| `Bash: rm -f <file>` (destructive) | **denied** — "deleting that file needs approval" | 1 |
| `Write` / file edit | **denied** — "needed approval … write permission … hasn't been granted" | 1 |

So "needs approval" headless = **denied** (no human/handler to say yes), but the mode still *lets side-effect-free
reads through*. Consequences:
- The t15b SDK result ("Bash auto-ran, `can_use_tool` not consulted") is specifically the **`echo`** case — a
  side-effect-free command. A mutating Bash command would have been denied, and `can_use_tool` still wouldn't have
  fired (the mode denies it before any prompt).
- For an unattended loop that must *write*, `default` is wrong — you need an explicit `--allowedTools`
  (e.g. `Write`, `Edit`, `Bash(touch *)`) or `acceptEdits`/`bypassPermissions`. `default` alone silently blocks all
  mutations.
- **The targeted fix is a `permissions.allow` rule (✅ VERIFIED t22, 2.1.337).** With
  `settings.json` `permissions.allow: ["Bash(touch *)"]`, the exact same `touch … && echo` that was **denied** with
  no rule **ran** (`permission_denials:[]`) — in `default` mode, no bypass. So a server can keep the safe default
  classifier *and* whitelist precisely the mutating commands it needs, instead of flipping the whole session to
  `bypassPermissions`. (The `model` setting is likewise honored under `-p`: `"model":"haiku"` → `init.model =
  claude-haiku-5-5`.)
- **`permissions.deny` DISABLES a tool outright, which is not the same as a permission-denial (t22).**
  `permissions.deny: ["Bash"]` → the model reports "the Bash tool is disabled in this session" and
  `permission_denials` is **empty** — the tool never reaches the permission layer at all. So don't look for a denied
  tool in `permission_denials` when it was removed by a `deny` rule; it simply isn't offered.
- This is the mechanism behind the `--permission-prompts` no-op on `echo` (§6): built-ins the mode auto-allows never
  reach the prompt layer that `none`/`host` governs.

## 7. Exit codes by outcome

| Outcome | Exit | stdout | stderr | Tag |
| :- | :- | :- | :- | :- |
| Success | 0 | result (text or json) / `result` event | empty (or warnings) | [DOC:headless "exits with code 0 on success"] [MATRIX A1, H1] |
| 5-hour usage limit | 1 | json: `is_error:true`, `api_error_status:429`, `api_error:usage_limit_reached` | empty | [CAPTURED tests/limit/README.md] (exit recorded there) [CAPTURED tests/limit/at-limit-result.json] |
| Bad API key (401) | 1 | `is_error:true`, `api_error_status:401`, result `Invalid API key` | empty | [MATRIX A2, A3] (raw not in tree) |
| Expired/revoked OAuth | `[UNKNOWN]` | Doc wording: `API Error: 401 OAuth ... token has expired`, `Failed to authenticate: OAuth token revoked` | — | [DOC:errors] only |
| Unknown flag | 1 | empty | `error: unknown option '<flag>'` | [MATRIX A6] |
| Prompt starting with `-` (unparsed) | 1 | empty | `error: unknown option '- …'` | [MATRIX M5, TB-prompt-dash]. Fix: pass after `--`. |
| No prompt with `--print` | non-zero `[UNKNOWN]` | — | `Input must be provided either through stdin or as a prompt argument when using --print` | [DOC:errors] |
| Unknown model id | 1 | `api_error_status:404`, `[claude-code:unrecognized_model]` | — | [MATRIX H9] |
| `--max-turns` reached | 1 | `subtype:"error_max_turns"`, `num_turns` = limit | — | [MATRIX H10] |
| `--max-budget-usd` reached | `[UNKNOWN]` | `subtype:"error_max_budget_usd"` (type) | — | [DOC:typescript] |
| Invalid `--json-schema` | non-zero `[UNKNOWN]` | — | `Error: --json-schema is not a valid JSON Schema` + validator text | [DOC:errors] |
| Managed settings unparseable (`-p`) | 1 | — | Named source + message | [DOC:errors] (exit 1 stated) |
| Stdin over 10 MB | non-zero `[UNKNOWN]` | — | clean error | [DOC:headless] |
| SIGTERM | 143 | none for the cut turn | — | [DOC:headless] |
| SIGINT | `[UNKNOWN]` (turn ends cleanly) | — | — | [DOC:headless] |
| Supervisor `timeout` kill | 124 is coreutils, not Claude; Claude's own code `[UNKNOWN]` | — | — | convention only |
| Wrapper-reported failure | the child's code N | — | `Error: Claude Code process exited with code N` (SDK/IDE wrapper message, not `claude -p` itself) | [DOC:errors] |
| Missing stdin | runs anyway | — | `Warning: no stdin data received in 3s…` | [CAPTURED tests/ctx/turn1.err] [DOC:headless "Piped input" says it continues with the command-line prompt] |

Notes:
- Exit `1` covers limit, auth, flag, model, and max-turns. Never branch on the code alone; read `is_error` and `api_error_*`.
- The docs say a failure inside the run (such as missing auth) is printed as the result on stdout, not on stderr [DOC:headless].

## 8. Captured gotchas found in this pass

1. Untrusted workspace silently drops project allow rules, even though `-p` skips the trust dialog. Captured stderr:
   `Ignoring 4 permissions.allow entries from .claude/settings.json: this workspace has not been trusted...` and
   `Ignoring 1 permissions.additionalDirectories entry...` [CAPTURED tests/ctx/turn1.err, resume1.err]. The `-p` help
   also says settings files that fail validation are silently ignored under `-p` [HELP]. Fix: put allow rules in user
   or managed settings, or trust the directory once interactively [CAPTURED tests/ctx/turn1.err names the trust step]. Whether user-level settings escape this check is [UNKNOWN] (inference, untested).
   Note the doc line "`-p` skips the workspace trust dialog" [HELP] is accurate; the consequence is the silent drop.
2. `subtype:"success"` with `is_error:true` on a limit stop (§1.1, §3.4).
3. `rate_limit_event` appears on every run; only `status:"rejected"` means a limit (§4.1).
4. `modelUsage` is cumulative on resume (§3.2).
5. No `api_retry` precedes a usage-limit result (§2.2).
6. `permission_denials` lists attempted calls only [MATRIX M4]; a denial with no entry is possible.
7. Docs error table wording for limits differs from captured wording (§4.3). Match structured fields.

## 9. Claims still needing live verification (`[UNKNOWN]` or doc-only)

1. Does stream-json require `--verbose`? (KB 04 says yes; no doc text read states it.) Test: run without `--verbose`, expect an error, exit non-zero. Cheap; no API call needed if it fails at argv parse.
2. Exact exit code for `--max-budget-usd`, `--max-turns` (confirmed 1), SIGINT, `--json-schema` invalid, stdin-over-10MB, no-prompt `--print`.
3. `--input-format stream-json` envelope: does the CLI accept the SDK user-message shape with `session_id`/`uuid` absent? How does closing stdin end the session? Needs a live run (costs a turn; do it on a disposable token).
4. `--replay-user-messages` output shape.
5. `system/api_retry` and `rate_limit_event` wire field sets when a retryable (not final) 429 occurs. Captures so far show only the final-limit path.
6. Full `rate_limitType` enum (`seven_day` as limiting type?) and `overageDisabledReason` values.
7. `api_error` enum beyond `usage_limit_reached`; `api_error_type` for 401 (`authentication_error`?).
8. Whether `apiKeySource: "none"` means OAuth-token auth (observed with OAuth and no API key; enum undocumented).
9. `--permission-prompts none` denial message wording and the exit code when everything was denied.
10. Whether a `-p` run that hits the 10-min background ceiling exits 0 or non-zero.
11. Exact wire names for the SDK message subtypes not listed in §2.1.
12. `--fallback-model` behavior with a limit (KB 08 says it does NOT cover limits; not checked against docs in this pass).

## 10. Sources

- https://code.claude.com/docs/en/headless (also `[DOC:headless]`)
- https://code.claude.com/docs/en/cli-reference (also `[DOC:cli-reference]`)
- https://code.claude.com/docs/en/errors (also `[DOC:errors]`; exit-code section under "Wrapper and IDE errors")
- https://code.claude.com/docs/en/agent-sdk/typescript (also `[DOC:typescript]`; SDKMessage, SDKResultMessage, capabilities)
- https://code.claude.com/docs/en/agent-sdk/streaming-output (also `[DOC:streaming-output]`)
- https://code.claude.com/docs/en/agent-sdk/streaming-vs-single-mode (also `[DOC:streaming-vs-single-mode]`)
- https://code.claude.com/docs/llms.txt (index used to locate the streaming pages)
- `claude --help` on 2.1.336 `[HELP]`
- Captured: `tests/limit/{atlimit-stream.jsonl,normal-stream.jsonl,at-limit-result.json,atlimit-debug.log,README.md}`, `tests/ctx/{turn1.json,resume1.json,turn1.err,resume1.err}`
- Recorded only: `tests/MATRIX.md` rows A1-A6, H1, H9-H11, M4, M5, TB-prompt-dash (raw not re-inspected here)
