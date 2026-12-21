# Local interactive seat rotation (macOS / tmux / Telegram)

This is a sanitized reference distribution of a local supervisor field-tested on macOS
on 2026-12-20/21. It complements the [Linux headless pattern](../supervisor-pattern.md);
it does not replace the Linux/systemd recommendation for unattended server jobs.

**Evidence:** the deployed baseline completed real quota-triggered handoffs, retained
conversation IDs, reattached Telegram bridges, and subsequently delivered replies.
The portable packaging here is tested with fake credentials, simulated quota responses,
and real isolated tmux process handoffs. It has not been independently redeployed against
live provider credentials on every OS. Linux CI exercises the offline/process mechanics;
launchd and interactive CLI behavior remain macOS deployment observations.

No real credentials, member identities, live bot configuration, account exports, production
session IDs, snapshots, or conversation data are distributed. Examples are placeholders only.

## What it does

The watcher checks supported tmux sessions every 30 seconds. A move requires:

1. The latest relevant transcript event is a structured assistant API error with
   `isApiErrorMessage: true` and `error: rate_limit`; a later request cancels that trigger.
2. A minimal live Anthropic probe confirms quota exhaustion/rejection. A successful probe
   can instead confirm the original seat's quota recovered, permitting a same-seat restart.
3. Exactly one process owns the conversation, the tmux identity matches, and no real
   background shell/node task would be interrupted. Claude's Git fsmonitor wrapper is
   treated as disposable metadata monitoring.
4. A candidate account is Active in the reconciled metadata, matches the source tier,
   authenticates, and is below 90% utilization in **both** quota windows. Selection spreads
   existing sessions before preferring lower utilization.

It saves the screen, recoverable editor draft and pending input, stops the old poller and
writer, checks their exit, then resumes the same conversation/cwd/model/flags. For Telegram
it also verifies the replacement bridge belongs to the new writer. It restores a draft
without Return only when the new editor is visibly empty; otherwise the draft remains
saved for recovery. It never selects a paid usage-credits menu.

There is a five-minute backoff when no suitable account exists or a handoff is deferred.
It does not poll the entire quota pool while all sessions are healthy. A probe is a real
minimal model request and consumes usage; it is not a free metadata-only endpoint.

## Coverage and deliberate limits

- Explicitly configured Telegram sessions and discovered **single-pane tmux** sessions
  started with `claude-as N --resume UUID` are supported. Raw Terminal windows, Codex
  sessions, sessions without an explicit resume ID, and ambiguous multi-pane identities
  are not automatically adopted.
- Multiple tokens for the same account do not create independent quota. Registry labels
  and tier metadata reflect operator-provided provenance, not an account-identity proof
  from an inference-only credential.
- Duplicate writers, real background jobs, collapsed pasted input/attachments, unknown
  Telegram bridge layouts, auth failures, and network failures are not grounds to kill
  a process or guess a replacement. Inspect status and resolve the blocker.
- This is **not exactly-once execution** of external effects. The first recovery turn is
  instructed to review/answer the user, not replay financial orders, payments, team posts,
  external writes, or background jobs. It may ask the user to resume such work.
  That prompt is guidance to the resumed model, not a capability-enforcing security gate.
- Signal handling is deliberately mode-specific: this code stops an already quota-blocked
  interactive process with SIGTERM and confirms exit. It is **not** a recommendation to
  terminate an active headless turn that way; the Linux pattern uses SIGINT first.
- Telegram input journaling is a local extension to the tested plugin layout. A plugin
  update can invalidate it. Current bridge files must contain the extension before a
  handoff. Already-running pre-extension bridges load it only on restart; their existing
  transcript and saved screen are the first-handoff recovery sources.

## Files and commands

| Item | Purpose |
| --- | --- |
| `bin/claude-as` | Launch a specific local seat, preserving the wrapper as its parent |
| `bin/claude-dash` | Live quota, tiers and process/session attribution |
| `bin/claude-seats` | Local process-to-seat summary |
| `bin/claude-tokens` | Inventory, member reconciliation, private registration, default and doctor |
| `bin/claude-rotate` | `status`, `pause`, `resume`, dry-run `once`, background `watch --apply` |
| `lib/seat_registry.py` | Validated credential/account metadata and private atomic writes |
| `lib/claude-seat-home` | Per-seat credential settings; shared projects/history, private login state |
| `lib/seat_rotation.py` | Detection, selection, handoff, journaling recovery and status |
| `telegram/` | Durable inbound journal, tested-layout patch helper |

Private installed state lives in `~/.config/anthropic/`:

| File | Meaning |
| --- | --- |
| `tokens.env` | Local seat number → OAuth credential and account label; secret |
| `seats.json` | Account membership/tier/status snapshot and reconciliation provenance |
| `INVENTORY.txt` | Generated inventory without secret credential values |
| `active` | Default seat for future unpinned launches; not a running-process assignment |
| `rotation.json` | Authoritative rotation policy and managed-session definitions |
| `rotation-state.json` | Last check and per-session status |
| `rotation.log` | Transition log; no deliberate message bodies or credentials |
| `handoffs/` | **Private conversation snapshots/drafts/pending input**, not public diagnostics |
| `backups/` | Private historical configuration/credentials; never a fallback token pool |

The Telegram session map is `~/.claude/channels/sessions.tsv`. Bot state is separately
scoped per conversation via `TELEGRAM_STATE_DIR`; never share one bot poller across writers.
The per-seat directories are `~/.claude/seats/NN/`. Do not renumber existing seats or
reuse retired identifiers. Changing the global default does not alter a live session.

## Install and configure

Prerequisites: an initialized Claude Code installation, Python 3.10+, tmux, and (for
Telegram) Bun plus the official Telegram plugin and an organization that permits channels.
Keep the CLI version and plugin compatibility under review; this is version-sensitive
operator tooling, not a provider-supported automatic rotation feature.

The installer copies **code only** and a disabled policy. It does not create a token,
copy example credentials, register a bot, relax Claude permissions, start a service, or
change an existing live session:

```sh
python3 reference-configs/local-rotation/install.py --launchd  # macOS; omit --launchd elsewhere
```

Existing tools cause refusal. Back up and review changes before explicitly choosing
`--overwrite`. The overlay builder also refuses to delete existing non-symlink seat data;
migrate any older profile's data deliberately instead of forcing it.

Initialize the private registry and import **your own** membership export (the example
CSV shows the supported columns). A membership export contains no OAuth credentials:

```sh
umask 077
# On a fresh install only; do not truncate an existing registry:
test -e ~/.config/anthropic/tokens.env || touch ~/.config/anthropic/tokens.env
claude-tokens sync --members /absolute/path/to/your-member-export.csv
claude-tokens register agent-a@example.org   # replace with an actual member; hidden credential prompt
claude-tokens register agent-b@example.org
claude-tokens default 1                     # use the assigned local seat, not an email suffix
claude-tokens doctor
claude-dash
```

`register` retains an existing account's number, allocates the next unused number for
new accounts, backs up the credential file, refreshes metadata and builds the seat overlay.
It does not independently authenticate the supplied credential or prove its account
identity. `claude-dash` performs the live authentication/quota check. An invalid credential
must be replaced; a quota-limited but valid one must wait or be rotated away from.

Edit `rotation.json` and replace the `probe_model` placeholder with a model ID confirmed
compatible with subscription OAuth in your environment (the dashboard prints its probe
model). The field-tested baseline used `claude-haiku-4-5-20251001`; availability is not a
permanent contract. Review the utilization threshold and same-tier policy before enabling.

### Telegram connection

Create a separate bot through BotFather, store its credential privately in that bot's
state directory `.env`, and configure `access.json` with your known numeric user ID:

```json
{"dmPolicy":"allowlist","allowFrom":["YOUR_TELEGRAM_USER_ID"],"groups":{},"pending":{}}
```

Follow the official plugin's setup/access instructions if pairing is needed. Do not copy
another person's IDs or widen access to make a test pass. Add a real-tab-separated mapping
using `examples/sessions.tsv.example` as the format reference. The state directory's `.env`
contains `TELEGRAM_BOT_TOKEN=...`; create/edit it privately, not in shell history or Git.

Patch the **installed, tested-layout** Telegram bridge explicitly:

```sh
python3 reference-configs/local-rotation/telegram/apply-journal.py /absolute/path/to/telegram/0.0.7
```

This backs up the source, refuses an unfamiliar layout, and installs `rotation-journal.ts`.
The bridge must restart to load it. The extension fsyncs accepted input before asynchronous
MCP delivery/download, preserves Telegram IDs, and excludes permission-reply replay.
Journal files remain private inside the bot state directory. A later handoff recovers
accepted message IDs missing from persisted user-channel input. Permission approvals are
not durable work items to be replayed against a replacement process.

Start the bot chat from the authorized Telegram account; send a connection test and verify
an actual reply. Bot registration and an existing process alone do not prove end-to-end
message delivery.

Launch the conversation with its original working directory and an explicit resume ID:

```sh
cd /path/to/project
tmux new-session -s my-agent 'claude-as 1 --resume YOUR_EXISTING_SESSION_UUID'
```

For explicitly configured Telegram sessions, add a policy entry like this (all fields are
operator-specific placeholders):

```json
{
  "name":"my-agent",
  "session_id":"11111111-2222-3333-4444-555555555555",
  "cwd":"/absolute/path/to/project",
  "telegram_dir":"/absolute/home/.claude/channels/tg-agent-a"
}
```

`claude-as` automatically adds the Telegram channel flag from the session map. Verify one
writer per conversation before testing a handoff. It reuses the existing conversation;
it does not clone it to implement account rotation. Cross-project resumes resolve by UUID
only if the transcript location is unique.

### Enable and operate

On macOS, after validating configuration and an end-to-end bot reply:

```sh
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.claude-seat-rotation.plist
claude-rotate resume
claude-rotate status
claude-tokens doctor
```

The launch agent restarts a failed watcher and runs at user login; it is not a pre-login
system daemon. Only one watcher can hold the rotation lock. `status` reports whether the
watcher actually runs, not just whether policy is enabled. `doctor` flags an enabled policy
without a live watcher. On Linux, a foreground `claude-rotate watch --apply` can exercise
this interactive reference, but a Linux service definition for it is not supplied.

Use `claude-rotate pause` to stop future handoffs after any one in progress finishes;
`resume` reenables them. A manual `once` is dry-run unless `--apply` is specified and refuses
while the background watcher holds the lock. `once --apply` is an explicit maintenance
action even when automatic policy is disabled. Do not forcibly kill a watcher mid-handoff.

Updates to credentials rebuild pins but do not hot-reload already-running Claude processes.
Use controlled stop/resume for a replacement credential. A selected token's account-side
Actions → Log out was observed to change its API response from 200 to an explicit revoked
OAuth 401; account revocation and quota exhaustion are different failure modes.

## Tests (no real accounts or API calls)

```sh
python3 tests/test-rotation-reference.py
python3 reference-configs/local-rotation/tests/test_rotation.py
python3 reference-configs/local-rotation/tests/test_seat_registry.py
python3 reference-configs/local-rotation/tests/test_installation.py
bun test reference-configs/local-rotation/tests/telegram-journal.test.ts
```

The rotation suite uses an isolated tmux server/socket and fake CLI/poller processes.
It verifies stop ordering, single-writer ownership, draft preservation without submission,
blocked/unknown states, pool exhaustion, same-tier selection, retry deduplication,
cross-project ambiguity, and pending Telegram IDs. It does not mutate a user's tmux server,
use real tokens, contact Telegram/Anthropic, or deliberately exhaust a subscription.

The installer/patch tests verify refusal to overwrite existing data, idempotence, private
credential pins and a disabled initial policy. Offline CI runs these on Linux and macOS;
that is not a claim that every fresh CLI release or future plugin layout has been verified.
