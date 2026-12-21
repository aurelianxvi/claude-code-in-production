# Authentication & token rotation

Source: code.claude.com/docs/en/authentication (fetched 2026-12-04). Precedence of API-key-over-OAuth VERIFIED
by test (see tests/).

## Authentication precedence (verbatim, highest first)

When multiple credentials are present, Claude Code chooses one in this order:

1. **Cloud provider** creds — when `CLAUDE_CODE_USE_BEDROCK` / `CLAUDE_CODE_USE_VERTEX` / `CLAUDE_CODE_USE_FOUNDRY` set.
2. **`ANTHROPIC_AUTH_TOKEN`** — sent as `Authorization: Bearer` (for an LLM gateway/proxy).
3. **`ANTHROPIC_API_KEY`** — sent as `X-Api-Key`. **In non-interactive (`-p`) mode the key is ALWAYS used when present.**
4. **`apiKeyHelper`** script output — for dynamic/rotating creds (short-lived tokens from a vault).
5. **`CLAUDE_CODE_OAUTH_TOKEN`** — long-lived OAuth token from `claude setup-token`. For CI/scripts without browser login.
6. **Anthropic profile / federation** creds (`ant` CLI / WIF).
7. **Subscription OAuth** from `/login` — default for Pro/Max/Ultra/Team/Enterprise.

### The load-bearing consequence (VERIFIED)

Because an API key (#3) outranks the OAuth token (#5), **a stray `ANTHROPIC_API_KEY` in the environment hijacks a
headless run.** Test (tests/): a valid `CLAUDE_CODE_OAUTH_TOKEN` + a *bogus* `ANTHROPIC_API_KEY` →
`api_error_status: 401`, `api_error_type: "authentication_error"`, `result: "Invalid API key"`, exit code 1.

**Rule for servers:** scrub `ANTHROPIC_API_KEY` (and `ANTHROPIC_AUTH_TOKEN` unless you mean to use a gateway) from
the environment of any OAuth-token process. A good supervisor drops these from the child environment explicitly —
an API key would otherwise outrank the OAuth token in `-p`.

## The server pattern: OAuth token in settings.json env

A reliable headless pattern is to put the token in the `env` block of `settings.json` (not the shell, not
`.credentials.json`):

```json
{ "env": { "CLAUDE_CODE_OAUTH_TOKEN": "sk-ant-oat01-…REDACTED…" } }
```

This works because the `env` block is written into the process environment at start, and `CLAUDE_CODE_OAUTH_TOKEN`
in the environment is a recognized credential. It survives restarts with no keychain and no interactive login —
ideal for a headless Linux box. See reference-configs/server-settings.json.

> Note on precedence: a shell-exported `CLAUDE_CODE_OAUTH_TOKEN` and the settings `env` one are the same variable;
> the settings `env` value is written into the process env and wins in most sessions (see 03-settings-json.md).

## Generate a long-lived token

```bash
claude setup-token          # opens browser OAuth (same as /login); prints a ~1-year token; saves nothing
export CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat01-…      # you place it wherever you authenticate
```

Requires a Pro/Max/Ultra/Team/Enterprise plan. The token can't establish Remote Control sessions or fetch
claude.ai connectors; locally-configured MCP servers still work. On a headless box run `setup-token` on a machine
with a browser, then copy the token over (it prints to the terminal, is not saved).

`claude auth status --text` shows auth method and, on v2.1.318+, a `Sign-in ends:` line (`loginExpiresAt`). Exits 0
if logged in, 1 if not. Useful as a healthcheck. Using Claude Code does NOT extend a login — renew before the
earlier end date.

## Multi-account / multi-seat token pools

Each account needs its **own config directory** via `CLAUDE_CONFIG_DIR` — it carries its own settings, session
history, credentials, and OAuth login:

```bash
alias claude-work='CLAUDE_CONFIG_DIR=~/.claude-work claude'
```

A common multi-seat layout gives each seat its own directory (e.g. `~/.claude-seats/NN/`) holding a distinct
account's `settings.json`. To run N independent seats on one box, give each its own `CLAUDE_CONFIG_DIR` and its own
`CLAUDE_CODE_OAUTH_TOKEN` in that dir's settings.json.

## Account-side view of tokens + cache scope (VERIFIED via console)

Observations from the claude.ai account console, applicable to any Team org:

- **A Claude Code OAuth token is an account session.** Each token minted by `claude setup-token` appears under
  claude.ai → Settings → **Account → "Where you're logged in"** as a `Claude Code token` row (with created date), and
  can be **revoked there** — the account-side kill switch for a specific token.
- **One Team org, many seats = the token pool.** A Team org has one seat per member account, each a distinct account
  with its own OAuth token(s). That is the physical basis of the multi-seat pool above.
- **Prompt cache is ORG/workspace-scoped, not per-token (VERIFIED, battery).** Rotating the token mid-session to a
  *different account in the same org* kept the warm cache (cache_read held ~18.5k; creation collapsed to ~21). So
  the tested same-org swap did not itself invalidate the shared prefix. This does not guarantee every swap is
  cache-warm: TTL expiry or a changed prefix can miss too. A different org does not share this cache boundary.
- **Seat tiers can be mixed within an org** (affects limits): different members may be on different plan tiers, which
  likely carry different 5h/7d quotas (see 08-). Don't assume a pool is homogeneous.
- **Overage setting matters:** if an org has usage credits/overage disabled, sessions stay on the normal ~1h
  prompt-cache tier (see 10-) and the "overage → 5-min TTL" degradation cannot trigger. If overage is enabled,
  account for that degraded-cache regime.

## Rotating tokens when a weekly/usage limit hits

There is **no built-in token rotator**. A working pattern:

1. Keep a pool of tokens (one per account), e.g. a file of `export CLAUDE_CODE_OAUTH_TOKEN=…` lines, or several
   `CLAUDE_CONFIG_DIR`s each with its own token.
2. Detect the limit from the run output (it is NOT a crash — the `-p` run returns an error result, exit 1).
   ⚠️ **Do not parse the human-readable notice.** A naive prose-scraping regex such as
   ```
   r"hit your [^\n]*limit[^\n]*?resets\s+(\d{1,2})(?::(\d{2}))?\s*([ap]m)\s*\(UTC\)"
   ```
   is **BROKEN against the real notice (TESTED 2026-12-04, MATRIX M6).** A token burned to exhaustion produced the
   verbatim notice `You've hit your 5-hour limit · resets 2:40pm (America/New_York)` — a tz **name**, not `(UTC)`.
   A regex that requires a literal `(UTC)` returns `None`, so a supervisor extracts no reset time and falls back to
   a flat wait, re-hitting the wall for up to ~5 h. **Fix: don't parse prose — read the epoch
   `rate_limit_info.resetsAt` from the `--output-format stream-json` `rate_limit_event` (status `"rejected"` when
   limited), per-window under `unifiedWindows.{five_hour,seven_day}.resetsAt`.** Or accept any `([A-Za-z_/]+)` tz.
   Full capture + event shape in 08-model-selection-and-limits.md.
3. **Option A (wait):** sleep until `reset + ~120s`, retry the same (un-dropped) work. An always-on session
   supervisor can simply wait rather than rotate.
4. **Option B (rotate):** stop the old attempt, select another account's config directory, and start a **fresh**
   `claude` process with the same `--resume` ID and explicit `--settings` credential pin. Merely changing a shell
   `CLAUDE_CODE_OAUTH_TOKEN` can be shadowed by settings; it does not update an already-running interactive process.
   Use this when spare seats are available and waiting is unsuitable. Share the conversation's `projects/`
   history store across config directories while keeping credentials and login identity private to each seat.

Either way: **put the work items back and never drop them** on a limit stop (re-queue on failure).

> Keep the credential pool and per-seat pins private (0600). Prefer selecting a prepared seat config over rewriting
> a settings file used by another live session. Multiple credentials for one account share its quota. Keep secret
> files outside repositories and web-served directories; snapshots/journals can also contain private conversation data.

### Two execution modes, two supervisors

- **Linux/headless:** [supervisor-pattern.md](../reference-configs/supervisor-pattern.md) uses fresh `-p` processes,
  machine-readable reset epochs, a single-writer lock and bounded per-seat cooldowns. Its executable
  [parsing/selection helpers](../reference-configs/rate_limit.py) have offline regression tests; the sketch still
  needs an application queue/prompt/delivery adapter.
- **macOS/interactive:** [local-rotation/](../reference-configs/local-rotation/) ships the sanitized local supervisor,
  registry tools, setup instructions and isolated tests. It combines a structured transcript quota error with a
  live quota probe, preserves the conversation/draft and Telegram bridge, and defers ambiguous handoffs. It is
  field-tested behavior with version-sensitive integration points, not a built-in Claude feature.

Do not treat a generic 429, authentication error, or UI prompt as proof of subscription exhaustion. With no
healthy candidate, wait/back off. A same-org cache observation is not a guarantee of permanent cache warmth:
TTL expiry or changed prompt inputs can still cause a miss. A supervisor must also avoid replaying completed
external effects; queueing and transcript recovery do not provide exactly-once execution.

## apiKeyHelper (alternative for rotating creds)

`apiKeyHelper` setting = a shell script that prints a key/token; re-run on an interval
(`CLAUDE_CODE_API_KEY_HELPER_TTL_MS`) and on 401/403. Good for vault-backed short-lived creds. Ranks above the
OAuth token (#4 > #5) — so if you use it, that's your credential, not the OAuth token. VERIFIED (test): with a
valid OAuth token in env AND an `apiKeyHelper` returning a key, auth uses the **helper's** key, confirming #4 > #5.

**MISMATCH M2 (verified) — a bad apiKeyHelper key STALLS, it does not fail fast.** The docs say apiKeyHelper
failures "fail within three attempts," but that's only for a helper that errors / times out / prints nothing. A
helper that *succeeds* and returns an invalid key produced **8+ `api_retry` (`authentication_failed`) events and was
still looping at 170 s** — the `-p` run never exited on its own. On a server, wrap every run in a wall-clock
timeout + stall watch, or a rotated/expired vault key will hang the session instead of erroring.

## bare mode caveat

`--bare` does **not** read `CLAUDE_CODE_OAUTH_TOKEN`, OAuth creds, or the keychain. Under `--bare` you must use
`ANTHROPIC_API_KEY` or `apiKeyHelper` (via `--settings`). Don't use `--bare` with the subscription OAuth token.

**VERIFIED 2026-12-04 (MATRIX M8):** same token in env — normal `claude auth status` → `loggedIn:true, authMethod:oauth_token`; `claude --bare auth status` → `loggedIn:false, authMethod:none`. So adding `--bare` to an OAuth-token supervisor silently logs it out (→ 401 every turn). A headless supervisor pattern must not pass `--bare`.

## Note on model vs. account when limited

There is no model fallback for a usage/weekly limit — the limit applies across all models, so the lever to keep
working is the **token/account** (wait or rotate), not switching models.
