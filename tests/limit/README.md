# Real usage-limit capture (2026-12-04)

A disposable workspace-standard OAuth token (redacted everywhere; never written to disk in these artifacts) was
burned to completion with 15 concurrent `claude -p` opus runs in an isolated `CLAUDE_CONFIG_DIR`
(`ANTHROPIC_API_KEY` unset; isolated from any other account). Every burner hit the 5-hour limit; probes afterward
confirmed the limit persists. This is the previously-[UNTESTABLE] usage-limit item, now tested.

## The verbatim notice (identical in text, json, stream-json, and --debug output)

```
You've hit your 5-hour limit · resets 2:40pm (America/New_York)
```

- Exit code: **1**
- json/stream-json result: `is_error:true`, `subtype:"success"`, `api_error_status:429`,
  `api_error_type:"rate_limit_error"`, `api_error:"usage_limit_reached"`, `api_error_origin:"first_party"`,
  `terminal_reason:"api_error"`
- No `Retry-After` header exposed by the CLI (`--debug` prints only the notice line).

## stream-json event shape at the limit

Order: `system/init` → `rate_limit_event` → `assistant` → `result`. The `rate_limit_event` when limited:

```json
{"status":"rejected","rateLimitType":"five_hour","resetsAt":1796413200,
 "overageStatus":"rejected","isUsingOverage":false,
 "unifiedWindows":{
   "five_hour":{"utilization":1.47,"resetsAt":1796413200,"status":"rejected","surpassedThreshold":1},
   "seven_day":{"utilization":0.15,"resetsAt":1796414400,"status":"allowed"}}}
```

`resetsAt` is a Unix epoch: 1796413200 = 2026-12-04 19:40 UTC = 2:40pm America/New_York.

## PARSER VERDICT — MISMATCH (MATRIX M6)

A representative reset parser requires a literal `(UTC)`:
`r"hit your [^\n]*limit[^\n]*?resets\s+(\d{1,2})(?::(\d{2}))?\s*([ap]m)\s*\(UTC\)"`.
Run against the real notice it returns **`None`** — the notice carries `(America/New_York)`, a tz name. The supervisor
loses the reset time and falls back to a flat 120 s wait. Fix: read the machine-readable `resetsAt` epoch from the
`rate_limit_event` instead of parsing prose (or accept any `([A-Za-z_/]+)` tz token).

## Files

- `atlimit-stream.jsonl` — full `--output-format stream-json --verbose` capture at the limit.
- `at-limit-result.json` — one burner's `--output-format json` result object at the limit.
- `atlimit-debug.log` — `--debug` run output (the notice line only; no Retry-After header).
