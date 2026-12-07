# 10 — Context assembly & compaction (what the model actually sees each turn)

**Status: EMPIRICALLY VERIFIED on a local workstation, Claude Code 2.1.336 + real transcripts (v2.1.307–2.1.336), 2026-12-04.**
This file corrects a prior wrong assertion (that the full on-disk transcript weighs on every turn / that headless `--resume` reloads the whole transcript). It does not. Proof below.

## The core fact
A Claude Code session does NOT send its full on-disk transcript to the model each turn. Each turn the model receives a **bounded working context**: the current (possibly compacted) conversation state + the new input. The `.jsonl` transcript on disk is an append-only *log* (every message, tool call, tool result, metadata) — it is NOT the context window and is not re-sent verbatim.

### Proof A — transcript bytes ≠ per-turn context
Isolated test session `<test-session-id>` (own throwaway `CLAUDE_CONFIG_DIR`, seat token for auth only):
- On-disk transcript after 3 turns: **179,223 bytes / 56 lines**.
- Each resumed turn's measured `usage`: `input_tokens` 2–4, `cache_read_input_tokens` ~18.7k, `cache_creation` 61–271.
- The model saw ~18.7k tokens of context, not 175 KB of raw JSONL. Transcript size and context size are different things.

### Proof B — auto-compaction is real and is what keeps big sessions alive
Real transcripts on this box carry `type:"system", subtype:"compact_boundary"` entries with `compactMetadata`. One concrete example (session `0acb7ca7…`, v2.1.307):
```
compactMetadata.trigger               = "auto"
compactMetadata.preTokens             = 238021     # context had grown to ~238k tokens
compactMetadata.postTokens            = 14996      # compacted down to ~15k
compactMetadata.cumulativeDroppedTokens = 223025   # ~223k tokens summarized away
compactMetadata.preservedMessages.uuids = [4 msgs] # only the 4 most recent kept VERBATIM
compactMetadata.durationMs            = 65882      # compaction took ~66s
compactMetadata.preservedSegment{head,anchor,tail}Uuid  # boundary pointers
```
After this boundary, every later turn runs off the **summary + the 4 preserved recent messages**, then grows again until the next boundary. Large real sessions compact repeatedly:
- 967 MB transcript → **62** compact boundaries
- 310 MB → 14 · 190 MB → 14 · 143 MB → 10 · this session (25 MB) → 16
The model never sees the whole 967 MB. It sees the rolling compacted window. (Matches the correction: *"it runs off the compacted summary of the transcript, not the full transcript each time."*)

## Interactive vs. headless (`claude -p --resume`) — the real difference
It is NOT about compaction. Compaction is a property of the **session's context**, so it applies identically whether you drive the session interactively or via headless resume. Both get [compacted summary + preserved/subsequent messages + new input] each turn.

The real difference is **process lifecycle + prompt cache**:
- Interactive: one resident process; context + system prompt stay warm in the server-side prompt cache across turns.
- Headless `claude -p --resume`: a fresh process per message; it reloads the session's working state from disk, then calls the API. It still **reuses the server-side prompt cache when warm.** Measured, two back-to-back headless resumes of `<test-session-id>`:
  - resume1: `input 2 · cache_read 18695 · cache_creation 271`
  - resume2: `input 4 · cache_read 18966 · cache_creation 61`
  Nearly the entire context came from `cache_read`, not fresh `input` — so consecutive headless turns are mostly cache hits, not cold re-sends. Context continuity held: both resumes correctly recalled a fact from turn 1.

## Controls (from `claude --help`, 2.1.336)
- `--autocompact <auto|tokens>` — auto-compact window size; `auto` (default) or an explicit floor (**minimum 100k tokens**). Lower → compacts sooner (smaller context, more summary loss); higher → bigger context before compacting.
  - **Default changed (seen in-product 2026-12-06):** *"Autocompact now defaults to 400K tokens … Auto will now compact near 400K instead of 1M."* So on a 1M-window model the `auto` default no longer rides to ~1M before compacting — it compacts near **400K**. Change per-session with `/autocompact` (or `--autocompact`). Relevant to long server sessions: expect a compaction boundary near 400K, not 1M, unless overridden.
- `--system-prompt-snapshot on|off` — `on` records the system prompt once and reuses it verbatim on every request/resume **"until the conversation is compacted"** (compaction re-renders it). Improves cache reuse.
- `--no-session-persistence` — don't save the session to disk (can't be resumed). `-p` only.
- `--exclude-dynamic-system-prompt-sections` — moves cwd/env/memory/git out of the system prompt into the first user message, for better cross-run cache reuse.
- `/compact` (interactive) triggers a manual compaction (`trigger` would differ from `"auto"`).

## Idle / background / cold compaction (NEW — binary-verified 2.1.337)
Source: string + schema extraction from the 2.1.337 executable (`.idleCompaction ?? !0` ⇒ default **ON**; settings schema field `idleCompaction` `.optional().describe("Set to false …")`; the feature's own `@internal` doc strings). Not yet behaviourally timed end-to-end — mechanism is from the shipped code/docs, so tag downstream claims `[BINARY-VERIFIED]` until a live timing run confirms.
- **What it is:** while a session is idle, Claude Code builds a **compaction summary in the background**. Once the session's **prompt cache expires** (goes cold during the idle gap), the next turn sends that ready summary **in place of the full context**, instead of re-sending the whole conversation at full (uncached) price. The binary calls this "the price behind the terminal's *Resume this conversation?* dialog."
- **Why it matters for servers:** this is the mechanism that makes a long-lived `claude -p --resume` session cheap across **idle gaps** — exactly the bursty-then-idle pattern of chat-driven agents (bursts of work separated by idle gaps). Warm cache → cheap resume (big `cache_read`); cache cold after idle → idleCompaction swaps in the summary so the next turn is not a full-price resend. The `--resume` server model (see 11) depends on this being on.
- **Controls (env/settings, names from the binary; defaults/exact semantics `[UNVERIFIED]` pending a live run):**
  - settings `idleCompaction: false` — opt out (default on).
  - `CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS` — size floor before idle compaction is eligible.
  - `CLAUDE_CODE_SLEEP_COMPACT_AFTER_MS` (+ `CLAUDE_CODE_SLEEP_COMPACT`) — idle delay before the background summary fires.
  - `CLAUDE_CODE_COLD_COMPACT` — governs compacting a cache-cold session.
  - related: `CLAUDE_AFTER_LAST_COMPACT`, `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE`, `CLAUDE_CODE_AUTO_COMPACT_WINDOW`, `DISABLE_AUTO_COMPACT`, `DISABLE_COMPACT`.
  - telemetry event `tengu_idle_compact_fired`; internal state `isIdleCompacting`/`markIdleCompacting`/`is_idle_compaction_on`.
- **Behavioural test (battery t05, 70-min idle, 2.1.337) — no observable effect on a small session:** a ~16–20K-token seed session was resumed after a **70-min idle** (past the ~1h cache expiry) with `idleCompaction` on vs off. The cold resume rebuilt **identically** either way — `cache_creation` ≈ 8003 (on) vs 8015 (off), `cache_read` = 12328 both — and **`compact_boundary=no` in BOTH** variants. The on/off `input_tokens` difference (2 vs 4) is noise. So on a session far below the context-window threshold, idle compaction produces **no measurable cold-resume saving and inserts no boundary**. This is consistent with the mechanism, not a contradiction: like auto/manual compaction, idle compaction only materialises a boundary when the conversation is **large enough to be worth summarising** (near the window / above `CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS`). A 20K-token session has nothing to compact, so the background summary — even if built — is never swapped in. **Operator consequence:** do NOT expect `idleCompaction` to cut cold-resume cost on modest sessions; its benefit appears only on long sessions approaching the context limit. `[VERIFIED small-session null result; large-session firing still UNVERIFIED-timing]`
  - Caveat on this run: the `idleCompaction=true` variant's **warm** turns logged `input:0 cache_read:0` — the 5-hour-usage-limit rejection signature, not a real measurement — so only the **cold** comparison above is trustworthy. The off-variant warm turns were healthy (`cache_read` 16544).

## Operator implications (servers)
- A giant transcript is not a per-turn cost or a context problem by itself — compaction bounds the context. Disk growth is the real concern (prune/rotate old `.jsonl`), not "the model re-reading 300 MB."
- For headless loops, keep turns close together to stay inside the prompt-cache window (big `cache_read`, tiny `cache_creation`); use `--system-prompt-snapshot on` and `--exclude-dynamic-system-prompt-sections` to maximize cache reuse.
- Compaction loses detail (223k tokens → a summary): anything that must survive long sessions belongs in a durable place (memory files, CLAUDE.md, written artifacts), not in reliance on scrollback.

## Open / not yet pinned (do NOT assert as fact)
- Exact auto-compact **trigger threshold**: one sample fired at `preTokens≈238k`. It depends on the model's context window and `--autocompact`. Needs multi-sample confirmation per model. `[UNVERIFIED-threshold]`
- Prompt-cache **TTL** — ✅ **RESOLVED: it's a GRADED, multi-breakpoint expiry, not one number.** The context (~21.9K here) is cached in layers that fall out at different ages: a **~3.8K recent slice** (5-min tier) turns over by ~20–35 min, **~5.8K more conversation history** (1-hour tier) falls out at ~60–70 min, and a **~12,328-token system+tools PREFIX** persists ≥120 min and **never cold-dropped** (`cache_read=12328` identical at 70/90/120 min). The single operational number: **conversation context stays cached for ~1 hour** (≥83% still cached at 60 min), with the prefix effectively always warm. Usage carries `cache_creation.ephemeral_1h_input_tokens` (not just `ephemeral_5m`) ⇒ **~1-hour tier, not 5 min.** Evidence runs:
  - **t06 — sliding-refresh / frequent-polling (clean pass, 05:46Z, quota replenished):** resumed at cumulative gaps 5/20/40/55/70/85 min, **all six `is_error:false`**, `cache_read` holding **~18,131 → 21,997 the whole way, never dropping**. ⚠️ **Read this correctly:** the gap labels are *cumulative elapsed* with a successful resume at each step, and **a cache read refreshes the entry's TTL**, so the largest *single* idle interval actually tested here is only **20 min** (the 20→40 step). What t06 proves is therefore: **a session polled at least every ~20 min stays warm indefinitely** (sliding refresh) — it does NOT by itself pin a single-interval TTL. It also confirms the earlier run's 55/70/85 zeros were the **5-hour usage limit** (`"resets 9pm (America/New_York)"` — `is_error:true`, all-zero usage), NOT a TTL miss; with clean quota those same gaps are fully warm.
  - **t05/t06b — single uninterrupted idles (70, 90, 120 min):** every one returned `cache_read=12328` (the prefix) + `cache_creation≈8003–9581` (the rebuilt tail), all `is_error:false`. The prefix read is **constant 12328 across all three** — it does not decay, confirming it's a stable always-warm segment, not a decaying entry.
  - **Operator consequence:** within ~1h of activity the **whole context** stays cached (big `cache_read`, ~0 `cache_creation` — cheapest); after a long idle you pay to **rebuild only the conversation tail** (~9.5K here) while the system/tool **prefix stays cached for free**; and polling at least every ~20 min keeps the *entire* context warm indefinitely (sliding refresh). The fresh-session-per-message pattern throws all of this away and re-sends everything uncached.
  - **t06c — tail-expiry pinned (single idles 35/50/60 min):** `cache_read` ~**18,131** + `cache_creation` ~**3,777** at all three (all `is_error:false`). So expiry is **GRADED / multi-breakpoint**, not one cliff:
    - **≤20 min:** full ~21.9K cached (read ~21.9K, create ~0).
    - **35–60 min:** only a **~3.8K** recent segment has expired (read ~18.1K, create ~3.8K). That piece fell out between **20 and 35 min** — consistent with the **ephemeral_5m** breakpoint (most-recent dynamic turn).
    - **70–120 min:** a further **~5.8K** of conversation history has expired (read ~12.3K, create ~9.6K). That bulk step happens between **60 and 70 min** — the **ephemeral_1h** boundary. The ~12.3K system+tools prefix persists beyond it (≥120 min).
  - **✅ RESOLVED — the operational pin:** the dominant conversation-history TTL is the **~1-hour (60–70 min) tier**; a small recent slice turns over inside ~30 min (5-min tier); the static prefix is effectively always warm. **Operator consequence:** a `-p --resume` resume is cheap for ~1h (≥83% of context still cached at 60 min); the big step-down is right at ~60–70 min, after which you rebuild conversation history but keep the system/tool prefix free; polling ≤20 min keeps everything warm indefinitely. The fresh-session-per-message pattern throws all of this away. Idle/cold compaction only fires after this expiry, not within it.
- Manual `/compact` metadata shape vs `trigger:"auto"`. `[UNVERIFIED]`
- Behaviour when a single turn's input alone exceeds the window. `[UNVERIFIED]`

Evidence files: `tests/ctx/turn1.json`, `tests/ctx/resume1.json`, `tests/ctx/resume2.json` (usage captures); compaction entry sampled read-only from real transcripts.
