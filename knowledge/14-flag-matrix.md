# CLI flag & subcommand matrix

Every top-level `claude` flag and subcommand (from `claude --help` on 2.1.337), with its **empirically
observed** behavior where we have tested it. Status legend:

- ✅ **VERIFIED** — observed on a real 2.1.337 install (test id in parens; see `tests/MATRIX.md`).
- 📄 **doc/help** — described by `--help`/docs, not yet isolated in a test.
- ⛔ **blocked** — can't verify in this environment (needs cloud/IDE/interactive TTY/API key).

Behaviors here are the *surprising/load-bearing* ones; routine flags are listed for completeness.

## Tool gating (how to restrict what Claude can do) — the full picture

These four mechanisms compose. Verified together this session:

| Mechanism | Scope | Effect | Status |
| :- | :- | :- | :- |
| `--tools X Y` | whole set | **ALLOWLIST**, not additive → the built-in set becomes exactly {X,Y}; everything else stripped, in **all** permission modes | ✅ (t17c) |
| `--disallowedTools X` | subtract | removes named tool(s) from whatever is otherwise allowed — **blocks even under `bypassPermissions`**; other tools stay usable | ✅ (t23) |
| `permissions.allow:["Bash(touch *)"]` | add | whitelists specific commands so default mode runs them (flips denied→allowed without full bypass) | ✅ (t22) |
| `permissions.deny:["Bash"]` | disable | disables the tool entirely — empty `permission_denials`, tool simply absent; **wins in every mode incl. bypass** | ✅ (t22) |

So: `--disallowedTools` and `permissions.deny` both hard-block; `permissions.deny` makes the tool vanish, while
`--disallowedTools` leaves the model aware it's "disabled in this session." Precedence: deny rules beat allow beat mode.

## Settings & MCP scoping

| Flag | Observed | Status |
| :- | :- | :- |
| `--setting-sources user,project,local` | restricts WHICH settings files load. **Headless default loads all three** (user+project+local). Each layer gates independently — e.g. a project `deny` and a local `deny` apply together by default; excluding a source drops its rules. Keep `user` included on a server (the OAuth token lives there). | ✅ (t24) |
| `--settings <file-or-json>` | load extra settings inline/from file | 📄 |
| `--mcp-config <files…>` | load MCP servers from JSON files/strings | ✅ (t08/t21) |
| `--strict-mcp-config` | load **only** `--mcp-config` servers; ignore all other MCP config. Project **`.mcp.json` is the MCP location that loads headlessly** — a project `.claude/settings.json` `mcpServers` block does **not** load under `-p` (never appears in init `mcp_servers[]`). | ✅ (t25) |
| `--add-dir <dirs…>` | widen the file tools' working-dir set — appears in init `additional_directories[]` | ✅ (t30) |
| `--disable-slash-commands` | disables all skills/commands — init `slash_commands[]` drops from 54 → **0** | ✅ (t30) |

**Tip: the `system/init` stream-json message is a cheap, turnless verification instrument.** It echoes `tools[]`,
`slash_commands[]`, `additional_directories[]`, `mcp_servers[]`, `agents`, `skills`, `plugins`, `model`,
`permissionMode`, `memory_paths`, `sandbox_enabled`, `output_style`, and more — so most flag effects can be confirmed
by diffing init alone, without spending a model turn (t30).

## Session identity & persistence

| Flag | Observed | Status |
| :- | :- | :- |
| `--session-id <uuid>` | the conversation uses that exact id; transcript written as `<projects>/<slug>/<uuid>.jsonl` | ✅ (t26) |
| `--no-session-persistence` | **no transcript written** (that uuid's file never appears); can't be resumed. `-p` only | ✅ (t26) |
| `--fork-session` (with `-r`/`-c`) | resuming writes a **new** session id and **keeps the original** transcript intact | ✅ (t26) |
| `-r/--resume`, `-c/--continue` | resume by id/name / continue most recent in cwd | ✅ (M-resume) |

## System prompt controls

| Flag | Observed | Status |
| :- | :- | :- |
| `--system-prompt <p>` | **replaces** the default system prompt; a directive placed here steers output (verified: planted token obeyed) | ✅ (t27) |
| `--append-system-prompt <p>` | **adds** to the end of the default prompt; directive obeyed while defaults remain | ✅ (t27) |
| `--exclude-dynamic-system-prompt-sections` | moves cwd/env/memory/git sections into the first user message (prompt-cache reuse); default system prompt only | 📄 |
| `--system-prompt-snapshot on\|off` | record the prompt once and reuse verbatim across requests/resumes (on) vs re-render each request (off) | 📄 |

## Isolation / minimal modes

| Flag | Observed | Status |
| :- | :- | :- |
| `--bare` | minimal mode; sets `CLAUDE_CODE_SIMPLE=1`; skips hooks/LSP/plugin-sync/attribution/auto-memory/CLAUDE.md discovery. **Auth is strictly `ANTHROPIC_API_KEY`/`apiKeyHelper` — OAuth & keychain are NEVER read.** Verified: with OAuth-only creds, `--bare` refuses → "Not logged in · Please run /login", exit 1. | ✅ (t28) |
| `--safe-mode` | disables USER customizations (skills/auto-memory/custom agents…) but keeps built-ins; auth+model+permissions normal; sets `CLAUDE_CODE_SAFE_MODE=1` | ✅ (t17) |
| `--restricted` | forces `permissionMode=default`, refuses bypass (exit 1), drops Bash/WebFetch/code-runners unless `--tools` names them, ignores user/project/local settings (managed + `--settings` still apply), confines file tools to working dirs | ✅ (t17) |

## Permission mode

| Flag | Observed | Status |
| :- | :- | :- |
| `--permission-mode <mode>` | choices: `acceptEdits`, `auto`, `bypassPermissions`, `manual`, `dontAsk`, `plan`. Headless with none set = `default`/manual (risk-aware: echo runs, touch/rm/Write denied). `auto` is an AI-judged classifier — see [06](06-permissions-and-safety.md). | ✅ (t16/t22/t29) |
| `--permission-prompts host\|none` | `none` = anything that would prompt is auto-denied | ✅ (t16) |
| `--dangerously-skip-permissions` / `--allow-dangerously-skip-permissions` | enable/offer full bypass | 📄 |

## Non-session subcommands (no model turn, no API)

| Command | Observed | Status |
| :- | :- | :- |
| `claude doctor` | health check; reads settings in cwd with **no trust prompt**; prints path/version/install method | ✅ (t29) |
| `claude auto-mode config\|defaults\|critique\|reset` | inspect/tune the `auto` classifier. `config`=effective, `defaults`=baseline (16 allow / 72 soft_deny / 1 hard_deny / 21 environment), `reset`=drop user `autoMode` section. See [06](06-permissions-and-safety.md) + `reference/auto-mode-defaults.2.1.337.json`. | ✅ (t29) |
| `claude accept-program [path]` | program-trust ledger; no path → lists changes ("Nothing to accept." on a clean box) | ✅ (t29) |
| `claude mcp …` | configure/manage MCP servers | ✅ (t08) |
| `claude plugin\|plugins …` | manage plugins | ✅ (t10) |
| `claude agents/attach/logs/stop/rm/respawn` | background-session lifecycle — see the dedicated table below | ✅ (t11/t18/t34) |
| `claude remote-control` | pair this machine as a claude.ai/mobile-controllable environment — see Environments table below (needs full-scope login token) | ✅ (t34) |
| `claude purge [path] -y` | delete a project's CC data (transcripts/tasks/file-history/`.claude.json` entry) from this machine; **`--dry-run` previews without deleting**, `--all` for every project, `-i` per-item | ✅ (t33) |
| `claude agents` / `--agent <name>` | `--agent <name>` runs the **main** session as a named custom agent — its prompt steers output (verified: planted token obeyed; control unaffected) | ✅ (t32) |
| `claude import`, `claude auth`, `claude setup-token`, `claude gateway`, `claude update/upgrade`, `claude install` | import config / auth mgmt / long-lived token / enterprise gateway / self-update / install a version | 📄 (install ✅ via side-by-side 2.1.300/337) |

## Output / streaming I/O (see [12](12-headless-io-surface.md))

`--output-format text\|json\|stream-json`, `--input-format text\|stream-json`, `--include-partial-messages` ✅ (t16),
`--json-schema`/`--max-budget-usd`/`--verbose` ✅ (t16). Stream plumbing (t31/t32):

- `--include-hook-events` ✅ — hook events arrive as `system` messages with subtype **`hook_started`** + **`hook_response`** (carry `hook_id`/`hook_name`/`hook_event`/`stdout`/`stderr`).
- `--replay-user-messages` ✅ — with `--input-format stream-json`, each stdin user message is re-emitted as a `type:user` line on stdout (ack).
- `--forward-subagent-text` ✅ — subagent text is forwarded into the parent stream carrying `parent_tool_use_id`.
- `--prompt-suggestions [true]` ⚠️ — accepted (no error) but **emitted no `prompt_suggestion` message in a headless single-turn `-p`** (t31b); likely SDK/interactive-only.

## Background sessions, attach & teleport (t34)

A background session is a full interactive agent loop detached from your terminal — not a `-p` turn.

| Command / flag | Observed | Status |
| :- | :- | :- |
| `claude --bg "<task>"` | starts a detached background session, prints its short id. **Prereqs (both enforced):** the cwd must be trusted (`projects[cwd].hasTrustDialogAccepted`) **and**, for `--permission-mode bypassPermissions`, `bypassPermissionsModeAccepted:true` must be set (accept `claude --dangerously-skip-permissions` once interactively, or seed it). Missing either → clear refusal, exit 0, no session. | ✅ (t34) |
| `claude agents --json` | lists active (interactive + background) sessions as JSON **without a TTY** (scriptable): `{pid,id,cwd,kind,sessionId,name,status,state}`. `--all` adds completed ones. | ✅ (t34) |
| `claude logs <id>` | streams the session's **live TUI buffer** (raw ANSI) — the actual rendered agent screen, not a plain log. | ✅ (t34) |
| `claude attach <id\|name>` | opens the background session **in this terminal** — enters the alt-screen (`?1049h`), prints "Attaching", renders the live session. Needs a TTY (verified via pty). `Ctrl+Z` drops back to your shell; the session keeps running either way. Partial name works. | ✅ (t34) |
| `claude stop <id>` | stops the background session (`stopped <id>`). `--any` / `rm` / `respawn` manage the rest of the lifecycle. | ✅ (t34/t18) |
| `--teleport [session]` | **interactive-only.** Headless → refuses with: *"--teleport starts an interactive session. It stopped here because output isn't going to a terminal and this folder isn't trusted…"* Needs a real TTY **and** a trusted folder. | ✅ (t34) |

## Environments (cloud vs self-hosted) & Remote Control (t34)

Three distinct things share the word "environment" — keep them apart:

| Thing | id / invocation | Observed | Status |
| :- | :- | :- | :- |
| **Anthropic-managed cloud env** | `env_01…` (kind `anthropic_cloud`, sub_type `ccr`) | Created from the web **New environment → Cloud** tab (name, repos, network access, network secrets, setup script, env vars). Backs **`--cloud`/web** sessions. Defaults: cwd `/home/user`, python 3.11 + node 20, limited network (`allow_default_hosts:true`). Personal by default; "Share with <your org>" makes it org-wide. **Archive is irreversible** and deletes its network secrets. | ✅ (t34, via web) |
| **Self-hosted env** | `--environment <ccpool_…>` | `--environment` help: *"Create a new cloud session that runs on the given self-hosted environment (ccpool_...)."* It accepts **only** a `ccpool_` id and **rejects an `env_01…` cloud id** outright: `Error: --environment expects a self-hosted environment id (ccpool_...), got "env_01…"`. So a web-created Cloud env is *not* usable here — `ccpool_` comes from a separate self-hosted-compute/bridge path (the API env record carries a `bridge_info` field). | ✅ reject tested; ⛔ no `ccpool_` pool to attach (needs BYO compute connected) |
| **Remote Control** | `claude remote-control` (or `/remote-control` in-session) | Pairs **your own machine** as an environment controllable from claude.ai/code or the mobile app (`--name`, `--spawn same-dir\|worktree\|session`, `--continue`, `--session-id`, `--settings`, `--chrome`). **Requires a full-scope login token:** with the server's inference-only token it refuses — *"Remote Control requires a full-scope login token. Long-lived tokens (from `claude setup-token` or `CLAUDE_CODE_OAUTH_TOKEN`) are limited to inference-only for security reasons. Run `claude auth login`…"* | ✅ (t34) |

**Auth-scope boundary (load-bearing for servers):** a headless OAuth/`setup-token` token is **inference-only** — fine for `-p`, MCP, hooks, bg sessions, but Remote Control (and anything needing account-scope) is refused until an interactive `claude auth login`.

## Not covered here — and the *tested* reason why (Windows is out of scope for this guide)

- **`--cloud [desc]` to CREATE a session is interactive-only** — verified: `claude -p --cloud "…"` errors
  `"--cloud cannot be combined with --print. Starting a new cloud session with --cloud is interactive only."`
  So it can't run under the headless `-p` battery by design. **Messaging an *existing* cloud session IS headless:**
  `claude -p "message" --cloud <session-id>` (find IDs at claude.ai/code). The full interactive create was driven
  end-to-end via the web (see [11](11-server-execution-modes.md) §3.0) — it's a *different execution model* (remote
  managed sandbox) than the `-p --resume` server pattern, not an entitlement wall.
- **`--environment <ccpool_…>` against a real `ccpool_` pool** — the flag, its exact accepted/rejected ids, and the
  `env_01…` vs `ccpool_` distinction are all tested above; what's missing is a self-hosted compute pool connected to
  the org (a BYO-compute/bridge provisioning step), which is the only way to obtain a live `ccpool_` id.
- **`--ide`/`--desktop`/`--chrome`** — need a GUI/IDE.
- **`--betas`** and other API-key-only flags — the battery authenticates by OAuth, no API key present.
