# 11 — Server execution modes: background sessions, cloud sessions, Remote Control vs the supervisor loop

**Status: DRAFT (2026-12-04), research only. Nothing here has been run on a live install.** Claude Code 2.1.336.

Tags used throughout:
- `[DOC url]` — stated in the official docs page at that URL (fetched 2026-12-04; WebFetch summaries of the page, not a line-by-line read of the full page unless noted).
- `[HELP cmd]` — read from `claude <cmd> --help` output on a local workstation (2.1.336). Help only; no session was started.
- `[UNKNOWN]` — could not confirm from docs or help. Needs empirical test.

Read-only research. No `claude` session was started, no background or cloud session was created, nothing under `~/.claude` was touched, no process was killed.

---

## 1. Bottom line

For a truly unattended server agent, the **supervisor loop driving `claude -p --resume`** (knowledge/05) is still the most robust option. The reasons, each tagged below:

- It is the only mode where Claude Code runs one bounded process per turn that **your** service manager owns (systemd `Restart=always`, `KillSignal=SIGINT`). [HELP daemon] says the background supervisor cannot be installed as a service in this build, so the bg mode has no equivalent of your systemd unit.
- Background sessions are documented as **stopped by a machine reboot or shutdown** and as **idle-stopped after about an hour**. [DOC agent-view.md] [HELP daemon]
- Cloud sessions and Remote Control are both **claude.ai-plan-gated** and, for Remote Control, need the local process to stay up. [DOC claude-code-on-the-web.md] [DOC remote-control.md]
- Self-hosted environments are the only "Anthropic queues, your hosts run" option, but they are **Team/Enterprise public beta, off by default**. [DOC self-hosted-environments.md]

Background sessions are the right tool for a **human-attached** long task on a machine you sit in front of, not for an unattended fleet.

---

## 2. Background sessions (`--bg`, `claude agents`, `attach`, `logs`, `stop`, `rm`, `respawn`)

### 2.1 What they are
- Start a session without a terminal: `claude --bg "<prompt>"`. [DOC agent-view.md] [HELP cli]
- The prompt is the positional argument. `--bg` combined with `-p`/`--print` is **rejected before any session is created**. [DOC agent-view.md] [DOC headless.md]
- Output: prints a short ID plus the management commands. [DOC agent-view.md]
- Research preview. [DOC agent-view.md]

### 2.1a ✅ VERIFIED end-to-end on a server (t11, 2.1.337)

Full lifecycle run headless in the VM, isolated config, no TTY:

- **`--bg` + `-p` conflict confirmed:** exact error `--bg and --print conflict: --print never starts the
  interactive session that 'claude agents' attaches to`. A background session **is a real interactive
  session** (not a `-p` one-shot) — that's the root reason, and why `logs` is a terminal replay (below).
- **Two pre-seed gates for a non-interactive server** (both otherwise require a one-time interactive step):
  1. **Bypass disclaimer** — `claude --bg --permission-mode bypassPermissions` errors `requires accepting the
     disclaimer first. Run 'claude --dangerously-skip-permissions' once interactively`. Pre-seed by setting
     top-level **`"bypassPermissionsModeAccepted": true`** in `$CLAUDE_CONFIG_DIR/.claude.json`.
  2. **Workspace trust** — otherwise `Workspace not trusted…`. Pre-seed `projects["<abs-cwd>"]
     .hasTrustDialogAccepted: true` (the M7 fix). Both together let `--bg` start with zero prompts.
- **Lifecycle (all verified):** start → prints `backgrounded · <id>` + the management commands → CC
  **auto-generates a `name`** from the task (e.g. "write bg marker file") → `claude agents --json --all`
  returns `[{id,name,status,state,…}]` (ended task shows `status:"idle", state:"done"`) → the task really
  ran (its Bash side-effect was present) → `claude logs <id>` returns the session's **raw ANSI terminal
  output** (escape codes, not clean text — a scraper must strip ANSI) → `claude rm <id>` → `removed <id>`,
  and `agents --json --all` returns to `count:0`.
- **Operator takeaway:** a server driving `--bg` should (a) never add `-p`, (b) pre-seed both flags above in
  the seat's `.claude.json`, (c) poll `claude agents --json --all` for `state=="done"` (don't parse `logs`),
  and (d) `rm` finished jobs to keep the list clean.

### 2.1b ✅ VERIFIED daemon supervisor + respawn (t18, 2.1.337)

The background **daemon is on-demand and transient**, confirmed end-to-end:
- **Before any bg session:** `claude daemon status` → `not running`.
- **Launching `--bg` auto-starts the daemon.** With a session present, `daemon status` reports
  `pid` / `version: 2.1.337` / `uptime` / **`origin: transient — started on-demand by \`claude --bg\` (pid …)`** —
  there is no installed service (matches the help: "Service install is disabled in this version").
- **State paths follow `CLAUDE_CONFIG_DIR`, not `~/.claude`.** With `CLAUDE_CONFIG_DIR` set, status showed
  `config: <CONFIG_DIR>/daemon.json` and `log: <CONFIG_DIR>/daemon.log` (the §2.3 `~/.claude/…` paths are the
  default-seat case; on a multi-seat server they are **per-config-dir**). Live sockets: `/tmp/cc-daemon-<uid>/<hash>/control.sock`.
- **`claude respawn <id>`** → prints `restarted <id>`; the session stays in the roster (`agents --json` still lists
  it) now running on the current binary. (This is the mechanism §2.2's "restarts itself onto the new version" uses.)
- **`claude daemon stop --any`** cleanly shuts the transient daemon → `daemon status` back to `not running`.
- **Operator takeaway:** you don't manage the daemon directly in normal use — `--bg` starts it, idle stops it
  (~1 h), `respawn` moves a session onto a new version, and `daemon stop --any` is the hard kill. On a multi-seat
  server each `CLAUDE_CONFIG_DIR` gets its **own** daemon + roster + sockets, so seats don't share a supervisor.

### 2.2 Hosting and lifetime
- Sessions run under a **separate supervisor process**, started "the first time you background a session or open agent view." Each session is its own Claude Code process under it. [DOC agent-view.md]
- "Background sessions don't need any terminal open to keep working." Closing the shell or agent view does not stop them. [DOC agent-view.md]
- Sleep: preserved; processes resume on wake. [DOC agent-view.md]
- **Reboot/shutdown stops running background sessions.** Afterward a session that last made progress within 48 hours shows `failed`; older ones show `stopped` with `ended while the background service was off`. Conversations are kept; attach or reply resumes. [DOC agent-view.md]
- **Supervisor stop:** on macOS and Linux, sessions stop unless a new supervisor connects within about a minute. [DOC agent-view.md]
- **Idle stop:** a finished or waiting session, unattached for about an hour, has its process stopped. Conversation stays on disk. Pinning with `Ctrl+T` keeps it running. [DOC agent-view.md] [HELP daemon: "Idle background sessions usually stop after about an hour"]
- **On-demand supervisor:** `daemon` help says "Service install is disabled in this version — the daemon runs on demand and exits once no client is connected and no background session is running." [HELP daemon]
- Auto-update: state persists on disk; the supervisor restarts itself onto the new version and moves idle sessions over; working/blocked/attached sessions are not interrupted. [DOC agent-view.md]

### 2.3 Where state lives [DOC agent-view.md]
| Path | Contents |
|---|---|
| `~/.claude/daemon.log` | supervisor log |
| `~/.claude/daemon/roster.json` | running sessions, used to reconnect after restart |
| `~/.claude/jobs/<id>/state.json` | per-session state. Docs say **not a stable interface**; use `claude agents --json`. |
| `~/.claude/jobs/<id>/tmp/` | per-session scratch, deleted with the session |
| `~/.claude/daemon.lock` | referenced in troubleshooting |

- `CLAUDE_CONFIG_DIR`, if set, moves all of this; the supervisor is then "a separate instance with its own sessions." [DOC agent-view.md]
- Transcripts: `~/.claude/projects/<project>/<session-id>.jsonl`. `claude rm` keeps the transcript; `claude --resume` still lists it. [DOC sessions.md]

### 2.4 Commands [HELP] [DOC agent-view.md]
- `claude agents [--json [--all]] [--cwd] [--permission-mode] [--model] [--effort] [--agent] [--settings] [--mcp-config] [--strict-mcp-config] [--add-dir] [--plugin-dir] [--restricted] [--setting-sources]` — opens agent view; `--json` prints active sessions as an array and exits "for scripts; works without a terminal". [HELP agents]
- `claude attach <id|name>` — opens it in this terminal; `←`/`/exit` returns to agent view, `Ctrl+Z` returns to shell. Name lookup needs a running process. [HELP attach] [DOC agent-view.md]
- `claude logs <id|name>` — prints recent terminal output. [HELP logs]
- `claude stop <id>` (alias `claude kill`) — stops it; "Its conversation is kept." [HELP stop] [HELP kill]
- `claude rm <id>` — removes from the list and deletes its worktree if safe; works on exited sessions; conversation kept for `--resume`. [HELP rm] [DOC sessions.md]
- `claude respawn <id>|--all` — restart so it picks up the current binary; "running or stopped, with its conversation intact." [HELP respawn] [DOC cli-reference.md]
- `claude daemon status|logs|run|stop [--any] [--keep-workers]` — `stop --any` stops the supervisor and its sessions unless `--keep-workers`. [HELP daemon] [DOC cli-reference.md]
- Docs recommend **polling `claude agents --json --all`**, not reading `~/.claude/jobs/`. [DOC agent-view.md]
- State values in `--json`: `working`, `blocked`, `done`, `failed`, `stopped`. `blocked` = "needs something from you before it can continue." [DOC agent-view.md]

### 2.5 Resume semantics (important for our loop)
- `claude --resume <full-id> --bg "<prompt>"` continues **under the same ID**, or starts a copy with a `note:` line. `--continue`, bare `--resume`, `--resume <name|path>` always start a copy. `--fork-session` copies on purpose. [DOC agent-view.md]
- **`-p --resume` against a running bg session does not send the prompt.** [DOC sessions.md] The doc says: piped or redirected input/output, or flags that read output such as `--output-format json`, make `claude --resume <session>` "send nothing and exit with status 1," printing the `claude attach <id>` command. `claude -p --resume <session> "prompt"` typed at a terminal "does the same." **Our supervisor's `claude -p --resume ... --output-format json` would therefore exit 1 on a session that is currently running as a bg session.** Keep the two modes on disjoint session IDs.
- A prompt starting with `/` or `!` is not sent to a running bg session, and neither is one sent while it waits on a question. [DOC sessions.md]
- Flags are not repeated on resume of a bg session: "Don't repeat launch flags" when reopening a running bg session. For other `--resume` they must be re-passed (`--mcp-config`, `--plugin-dir`, `--add-dir`, `--settings`, `--tools`, `--allowedTools`, `--disallowedTools`, `--fallback-model`). [DOC sessions.md]
- Resumed sessions on the `-p` path start in `claude -p`'s default mode unless the session ended in plan mode. [DOC sessions.md]

### 2.6 Permissions when nobody is attached [DOC agent-view.md]
- A permission decision, sandbox prompt, or MCP input request puts the row in **Needs input**; the process stays alive, paused.
- "Replying from the peek panel does not answer a permission prompt." Attach with `→` (empty reply input) to answer the dialog.
- Starting mode for `--bg`: as a new `claude` session in that directory would start. `permissions.defaultMode` is honored for dispatches from agent view.
- `bypassPermissions` "needs your acceptance of the bypass disclaimer on record"; without it the session may start in Manual mode with `Bypass permissions was requested at launch and ignored`. **Unknown whether this is a blocker on a fresh headless server** — see §7.
- Trust: `claude --bg` checks workspace trust first; in a script with no dialog it exits with `Workspace not trusted`. [DOC agent-view.md] [DOC cli-reference.md] Pre-trust method for a headless box: [UNKNOWN].
- Subscription: each session "uses your subscription quota independently"; no limits section was retrieved in full. [DOC agent-view.md]
- Auth troubleshooting lists `/login` or setting an API key, then `claude respawn`. Implies API-key auth works. [DOC agent-view.md] (not tested)
- Worktree isolation: in a git repo, bg edits go to a worktree under `.claude/worktrees/` unless `worktree.bgIsolation` is `"none"`. Outside git, sessions write into the working directory directly — "avoid dispatching parallel sessions that edit the same files." [DOC agent-view.md]

### 2.7 Limits called out in docs [DOC agent-view.md]
- Research preview; shortcuts may change.
- Shares subscription rate limits; ten agents use quota about ten times as fast.
- **Background sessions run on your machine** and stop on shutdown.
- Subagents a session spawns are not separate rows.

---

## 3. Cloud sessions (`claude --cloud`, `--environment ccpool_...`, `--teleport`)

### 3.0 VERIFIED LIVE (2026-12-06, drove a real cloud session via claude.ai/code)

Created and ran a throwaway cloud session end-to-end (then deleted it). Ground truth about the sandbox:

- **Creation is interactive-only.** `claude -p --cloud "<task>"` errors: *"--cloud cannot be combined with --print.
  Starting a new cloud session with --cloud is interactive only."* You create from an interactive TTY or from
  **claude.ai/code**. **Messaging an existing session IS headless:** `claude -p "<msg>" --cloud <session-id>`.
- **The sandbox is a Firecracker microVM.** `uname -a` → `Linux vm 6.18.44-fc-v1252 … x86_64 x86_64 GNU/Linux`
  (the `-fc-` kernel = Firecracker). **Ubuntu 24.04.5 LTS, x86_64, 4 vCPU (`nproc`=4), runs as `root`, `pwd`=`/home/user`,
  hostname `vm`.** (Note: x86_64 — different arch from a local aarch64 install; build/test assumptions must not bake in arch.)
- **Session identity:** the URL/id is `https://claude.ai/code/session_01…` (prefix `session_`, not a UUID). The web UI
  auto-names the session from the first prompt and shows it as "Running Cloud" in the sidebar.
- **The runner wires the VM with a large `CLAUDE_CODE_*` env set** (names only; I redacted values). Notable ones that
  reveal the architecture: `CLAUDE_CODE_REMOTE_SDK_URL`, `CLAUDE_CODE_REMOTE_SESSION_ID`,
  `CLAUDE_CODE_REMOTE_ENVIRONMENT_TYPE`, `CLAUDE_CODE_REMOTE_HERMETIC_MODE`, `CLAUDE_CODE_CONTAINER_ID`,
  `CLAUDE_CODE_ENVIRONMENT_RUNNER_VERSION`, `SESSION_INGRESS_URL`, `ANTHROPIC_BASE_URL`,
  `CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST`, `CLAUDE_CODE_JIT_POLICY_AFTER_STARTUP`,
  `CLAUDE_CODE_MCP_NO_REDIAL_AFTER_POLICY_REFUSAL`, `CLAUDE_CODE_CHILD_SESSION`/`CHILD_NOTES_DIR`/`WORKER_EPOCH`,
  `CLAUDE_CODE_MESSAGING_SOCKET`, `CLAUDE_AUTO_BACKGROUND_TASKS`, the artifact subsystem
  (`CLAUDE_CODE_ARTIFACT_DB`/`ASSETS`/`TYPE_CATALOG`/`MULTI_FILE`/`TYPE_CLOUD_CREATE`), `CLAUDE_CODE_GZIP_REQUEST_BODIES`,
  `CLAUDE_ENABLE_STREAM_WATCHDOG`, `CLAUDE_CODE_SESSION_ATTENDED`, `CLAUDE_CODE_DIAGNOSTICS_FILE`, and more:
  `CLAUDE_CODE_REMOTE`, `CLAUDE_CODE_HOSTED_DESKTOP`, `CLAUDE_CODE_ENTRYPOINT`, `CLAUDE_CODE_EXECPATH`,
  `CLAUDE_CODE_VERSION`, `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH` (cloud caps subagent nesting),
  `CLAUDE_CODE_USE_CCR_V2`/`CCR_PRELOAD_CLAUDE` (the "CCR" remote runtime), `CLAUDE_CODE_SYNC_PLUGINS`/`SYNC_SKILLS`/
  `SYNC_SESSION_REFS` (plugins/skills are **synced** into the VM from your account), `DOCUMENTS_MCP_SCRATCH_ROOT`,
  `CLAUDE_SESSION_INGRESS_TOKEN_FILE` + `CLAUDE_CODE_MESSAGING_TOKEN` (ingress auth), `CLAUDE_CODE_INCLUDE_PARTIAL_MESSAGES`,
  `CLAUDE_CODE_REMOTE_SEND_KEEPALIVES`, `CLAUDE_CODE_ORGANIZATION_UUID`/`ACCOUNT_UUID`/`USER_EMAIL`. So a cloud session is
  "hermetic/remote" mode, host-managed provider, with background-tasks + artifacts + messaging-socket + plugin/skill
  sync all wired in, reached over an authenticated **session ingress** channel.
- **Two product changes surfaced in-session (2026-12-06):** *"Autocompact now defaults to 400K tokens"* — Auto compacts
  near **400K** instead of 1M (changeable via `/autocompact`); and *auto* is now the default permission mode. Both are
  product-level shifts worth reflecting in `knowledge/10` and `knowledge/06`.
- **The web "Environment" selector** (what `--environment` targets) offers: **Local** (downloads the desktop app —
  local exec), **Auto** ("chooses based on repository", the default), **Default** (a named cloud environment with its
  own editable settings; sessions attach repositories to it), and **New environment**. The activity panel shows the
  session's Environment (Default, "Edit cloud environment", "Add repository…"), Context size, and Connectors.
- **Default permission mode in the product is now `auto`** — a product dialog on first load states: *"Auto mode is now
  Claude Code's default permission mode … Claude checks each tool call for risky actions and prompt injection before
  executing, runs the ones it assesses as lower-risk, and blocks the rest."* — independent corroboration of the
  `auto`-mode classifier mapped in `knowledge/06` (t29).

**Server takeaway:** cloud sessions are a *managed remote-sandbox* execution model (create interactively / via web, then
drive headlessly by `session_…` id), distinct from the local `-p --resume` supervisor loop a reference deployment uses. If you
want unattended server automation you still want the local loop; cloud is for hand-off / web-driven / multi-device work.

### 3.0a VERIFIED (2026-12-06, t34) — attach/teleport, env ids, remote-control token scope

Closed the last interactive/self-hosted corners with tested behavior on 2.1.337 (battery VM) + the web.

- **Background-session lifecycle is fully verified** (t34, complements t11/t18): `claude --bg "<task>"` starts a detached
  session **iff** the cwd is trusted (`projects[cwd].hasTrustDialogAccepted`) and `bypassPermissionsModeAccepted:true` is
  set; missing either gives a precise refusal (`Workspace not trusted…` / `--bg with bypassPermissions requires accepting
  the disclaimer first`), exit 0, no session. `claude agents --json` lists sessions **without a TTY** (scriptable).
  `claude logs <id>` streams the **live TUI buffer** (raw ANSI). `claude attach <id>` **opens it in the terminal** —
  enters the alt-screen (`?1049h`), prints "Attaching", renders the live session (verified via pty). `claude stop <id>`
  → `stopped <id>`. This answers §7 items 3 & 4 (the bg start prereqs and the script-side pre-trust mechanism).
- **`--teleport` is interactive-only.** Headless it never starts a session — refuses with either *"…starts an
  interactive session. It stopped here because output isn't going to a terminal and this folder isn't trusted…"* or
  *"No session ID provided for teleport."* Needs a real TTY + a trusted folder.
- **`--environment` accepts ONLY a self-hosted `ccpool_…` id.** It **rejects** an Anthropic-managed cloud env id with an
  explicit error: `Error: --environment expects a self-hosted environment id (ccpool_...), got "env_01…"`. These are two
  different object types — see the env-id taxonomy below.
- **Env-id taxonomy (tested):** the web **New environment → Cloud** tab creates an **Anthropic-managed** env whose id is
  **`env_01…`** (`kind:"anthropic_cloud"`, `sub_type:"ccr"`, cwd `/home/user`, python 3.11 + node 20, limited network
  `allow_default_hosts:true`; create = `POST /v1/environment_providers/private/organizations/<org>/cloud/create`). It is
  **Personal** by default (shareable org-wide), `can_start_sessions:true`, carries a `bridge_info` field (null for
  managed). **Archive is irreversible** and deletes its network secrets. This `env_01…` object drives **`--cloud`/web**
  sessions — it is **not** a `ccpool_` id and `--environment` won't take it. A real `ccpool_` id only comes from a
  self-hosted compute pool connected to the org (the §4 runner/bridge path), which needs Owner-enabled BYO compute.
- **Remote Control auth boundary (load-bearing):** `claude remote-control` refuses the server's token —
  *"Remote Control requires a full-scope login token. Long-lived tokens (from `claude setup-token` or
  `CLAUDE_CODE_OAUTH_TOKEN`) are limited to inference-only for security reasons. Run `claude auth login`…"* So the
  **headless OAuth/setup-token is inference-only**: fine for `-p`, MCP, hooks, and bg sessions, but Remote Control (and
  any account-scope operation) needs an interactive `claude auth login`. The pairing UI lives at web **New environment →
  Remote Control** (`claude remote-control` / `/remote-control`), full CLI surface: `--name`,
  `--spawn same-dir|worktree|session`, `--continue`, `--session-id`, `--settings`, `--[no-]chrome`.

### 3.1 What they are
- A cloud session runs on **Anthropic-managed infrastructure** (an isolated VM per session) by default, or on your self-hosted environment when routed there. [DOC claude-code-on-the-web.md] [DOC self-hosted-environments.md]
- Keeps running after your laptop closes; check or steer from any device. [DOC claude-code-on-the-web.md]
- "There's no separate charge for the cloud VM"; it counts toward plan usage limits. [DOC claude-code-on-the-web.md]
- Plans: Pro, Max, Ultra, Team; Enterprise with premium or Chat+Claude Code seats. Custom roles may need the cloud-sessions permission. [DOC claude-code-on-the-web.md]
- `--cloud` requires an Anthropic account and is **not available on Amazon Bedrock, Google Cloud's Agent Platform, or other third-party providers**. An LLM gateway set only by `ANTHROPIC_BASE_URL` does not count as third-party for this check. [DOC claude-code-on-the-web.md]
- Teleport requires claude.ai subscription auth. [DOC claude-code-on-the-web.md]

### 3.2 Commands [HELP] [DOC cli-reference.md] [DOC claude-code-on-the-web.md]
- `claude --cloud "<task>"` — new cloud session for the **current repo**. The VM clones the GitHub remote at the **current branch**, not your local checkout; unpushed local commits are missing. [DOC claude-code-on-the-web.md]
- `claude -p "<msg>" --cloud <session-id>` — queues a message into an existing session and exits. `--output-format json` gives `{ok, session_id, url}`. `--cloud <session-id>` without `-p` is refused. [DOC claude-code-on-the-web.md]
- `--environment ccpool_...` — "Create a new cloud session that runs on the given self-hosted environment." Requires v2.1.224+. [HELP] [DOC cli-reference.md] **✅ Tested (t34): accepts only `ccpool_…`; rejects an `env_01…` managed-cloud id outright. See §3.0a.**
- `--teleport [session]` — pull a cloud session into the local terminal; needs a clean git state, the same repo, and the session branch pushed. Teleport copies the conversation; new local work does not appear in the cloud session. [DOC claude-code-on-the-web.md]
- `--remote` is a deprecated alias for `--cloud`. [DOC cli-reference.md]

### 3.3 Operational facts
- Inactivity: "Cloud sessions stop after a period of inactivity and the session's VM is reclaimed." Waiting for an MCP connector approval counts as inactive. Exact duration: [UNKNOWN] (not extracted).
- Shell commands running at expiry are recorded as stopped; Claude is told which ones so it can rerun them. [DOC claude-code-on-the-web.md]
- Permission modes in cloud sessions: chosen from the dropdown; resumed in the mode they were in. [DOC claude-code-on-the-web.md]
- Security: Anthropic-hosted VMs have network access limited by default; git credentials and signing keys stay outside the sandbox; a proxy authenticates. [DOC claude-code-on-the-web.md]
- Sessions are visible in claude.ai/code, sharable, archivable. [DOC claude-code-on-the-web.md]
- Limits: shares rate limits with all usage; default command timeouts exist and can be changed (see cloud-environments page, not read). [DOC claude-code-on-the-web.md]
- Transcript storage for Anthropic-hosted sessions: [UNKNOWN]. The self-hosted page says that for self-hosted sessions prompts, responses and tool results go to `api.anthropic.com` and Anthropic stores the transcript [DOC self-hosted-environments.md "What stays on your infrastructure"]; the cloud page was not checked for the equivalent statement.

---

## 4. Self-hosted environments (the cloud-session control plane on your hosts)

- **Plans:** public beta on **Team and Enterprise**; **off by default**; an Owner enables "Allow self-hosted environments" on claude.ai Cloud environments admin page. [DOC self-hosted-environments.md]
- Not available with Zero Data Retention or HIPAA configuration. [DOC self-hosted-environments.md]
- Parts: **environment** (created in claude.ai admin), **environment secret** (shown once, "environment key"), **runner** (long-lived process you run; registers, polls, spawns a Claude Code child per session), **session**. [DOC self-hosted-environments.md]
- Anthropic's control plane queues the session; a runner claims it with a lease (~60 s after polling stops, then requeue takes minutes). [DOC self-hosted-environments.md]
- Network: **outbound HTTPS only; "Anthropic never connects into your network."** Inference still goes to `api.anthropic.com` unless configured for Bedrock/Agent Platform. [DOC self-hosted-environments.md]
- Runner flags of note: `--capacity`, `--drain-grace-sec` (default 0 = exit when sessions finish), `--retire-at <epoch>` (for hosts destroyed without SIGTERM), `--defer-shutdown-max-min`, `--release-idle-session-min`. [DOC self-hosted-environments.md] Exact defaults beyond capacity: [UNKNOWN].
- Shutdown: SIGTERM drains; "A turn that outlives the kill is still lost." Without `--retire-at`, a signal-less kill is recorded as a lost worker and the session requeues. [DOC self-hosted-environments.md]
- Runner is locked to one **owner** (user account, or Claude Tag agent) once it claims its first session. [DOC self-hosted-environments.md]
- Billing: same as Anthropic-hosted sessions (org Claude Code usage). [DOC self-hosted-environments.md]
- Not yet routed here: Claude Security, Code Review. [DOC self-hosted-environments.md]
- Git: GitHub/GHES by default; other hosts only via `--environment` dispatch. [DOC self-hosted-environments.md]

---

## 5. Remote Control (`claude remote-control`, `claude --remote-control`)

- Not a headless server mode. It exposes a **local** session to claude.ai/code or the Claude app. "Claude and its commands run on this computer… Keep this computer awake and this command running, or the session stops." [HELP remote-control] [DOC remote-control.md]
- Outbound HTTPS only; no inbound ports. [DOC remote-control.md]
- Subscription required (Pro, Max, Ultra, Team, Enterprise). **API keys not supported.** On Team/Enterprise an Owner enables it. [DOC remote-control.md] **✅ Tested (t34): also refuses a long-lived OAuth/`setup-token` token — those are inference-only; needs an interactive `claude auth login` (full-scope). See §3.0a.**
- Server mode: `claude remote-control [--spawn same-dir|worktree|session] [--capacity N (default 32)] [--create-session-in-dir]`. [HELP remote-control]
- **Server mode gives up after roughly 10 minutes of extended network outage and the process exits.** [DOC remote-control.md]
- Stopped server: sessions come back via `claude remote-control --continue` / `--session-id` within about four hours. [DOC remote-control.md]
- Remote Control transcripts are stored on Anthropic servers while connected. [DOC remote-control.md]
- Requires an interactive-capable `claude` process (`--sandbox`/`--no-sandbox` removed in v2.1.300). [HELP remote-control] [DOC remote-control.md]
- **Verdict:** a way to drive a machine you control from a phone. Not a fit for unattended batch work.

---

## 6. Comparison and recommendation

| Criterion | Supervisor loop + `claude -p --resume` (KB 05) | Background sessions (`--bg`) | Cloud (`--cloud`) | Self-hosted env (`--environment`) | Remote Control |
|---|---|---|---|---|---|
| Survives reboot | Yes, via systemd unit (VM-verified, KB 05) | **No** [DOC agent-view] | Yes (Anthropic VM) [DOC cloud] | Runner must be restarted by you; lost turns are lost [DOC self-hosted] | **No** [DOC remote-control] |
| Service-manager control | Full (systemd `Restart=`, `KillSignal=SIGINT`) | Supervisor not installable as service in this build [HELP daemon] | None (managed by Anthropic) | Runner under your orchestrator | None |
| Per-turn exit code & JSON | Yes (`--output-format json`, exit codes) | No; poll `agents --json` | Queue reply `{ok,...}` only | Via cloud | No |
| Auth options | `setup-token` OAuth or API key (KB 02) | claude.ai login; API key mentioned in troubleshooting [UNKNOWN for headless] | claude.ai account only | Anthropic control plane; Bedrock/Agent Platform optional for inference | claude.ai subscription only |
| Idle/limit behaviour | Our loop sleeps to reset (KB 08) | Idle-stop ~1h; quota shared [DOC] | Inactivity expiry [DOC]; shared quota | Shared quota | Process exits on prolonged outage |
| Plan / availability | Any | Research preview | Pro/Max/Ultra/Team/Enterprise; not Bedrock/Vertex/Foundry | Team/Enterprise public beta, off by default | Subscription; not API keys |
| Interactive prompts | Denied by `-p` (KB 06) | Parked as "Needs input" until attached [DOC] | Asks in browser | Per session | Asks in the remote UI |

**Recommendation for a server fleet:** keep the **supervisor loop over `claude -p --resume`** under systemd. It is the only mode where you own process lifetime, exit codes, reset-time sleep, and auth source, and it survives reboot. Concretely:

1. Do not add `--bg` to that loop. Keep one mode per session ID; a `-p --resume` against a live bg session exits 1 [DOC sessions.md].
2. Use `claude agents --json --all` only for monitoring a human-attached box, not as the queue.
3. Consider **cloud or self-hosted environments** only for tasks that need a GitHub repo, can tolerate inactivity expiry, and fit the plan. Treat self-hosted as beta and evaluate separately.
4. Use **background sessions** on a workstation for supervised long tasks where you attach and answer prompts. Do not rely on them across reboots.
5. Use **Remote Control** only to steer a machine from a phone.

---

## 7. Claims that still need empirical verification on a real install

Each of these is either doc-only, help-only, or unknown. Test on a disposable Linux VM before relying on it.

1. **bg survives the launching shell closing on Linux, including under a systemd unit or cron** [DOC agent-view.md says yes; not tested here].
2. **Can `claude daemon run` be wrapped in our own systemd unit as a persistent supervisor?** [HELP daemon: "Service install is disabled in this version."] Whether a hand-written unit is supported: [UNKNOWN].
3. **bg session start prereqs** — ✅ **RESOLVED (t34, §3.0a):** needs cwd trust **and** `bypassPermissionsModeAccepted` for a bypass session; each missing one gives its own precise refusal. (Fresh-server *API-key* auth specifically still untested, but the gating mechanism is now known.)
4. **Pre-trusting a directory for `claude --bg` in a script** — ✅ **RESOLVED (t34, §3.0a):** seed `projects[<cwd>].hasTrustDialogAccepted=true` (+ `hasCompletedProjectOnboarding`) and `bypassPermissionsModeAccepted=true` in `.claude.json`; the session then starts with no dialog.
5. **`-p --resume <running bg id> --output-format json` exits 1 without sending** — doc claim [DOC sessions.md]; verify exact exit code and stderr.
6. **Idle-stop timing (~1 h) and whether an unattended session blocked on a permission prompt is ever stopped** [DOC agent-view.md; the blocked-state exemption is "pinned or attached/working/waiting" — verify].
7. **Usage-limit behaviour of a bg session** — what state it shows, whether it auto-retries, whether it burns the reset window. [UNKNOWN].
8. **`claude stop` / SIGINT on a bg session preserves the in-progress turn** — docs say conversation kept but do not say whether a mid-turn stop is recorded [UNKNOWN].
9. **Cloud session inactivity timeout duration** [UNKNOWN; not extracted from cloud-environments page].
10. **Whether our account plan and org allow `--cloud` / self-hosted environments** [UNKNOWN; depends on account].
11. **`claude respawn --all` after an update, on a box with many sessions** — docs say it works; no timing data [UNKNOWN].
12. **`claude daemon` roster and `state.json` behaviour under `CLAUDE_CONFIG_DIR` per seat** — docs say a separate supervisor per config dir [DOC agent-view.md]; verify with two seats.
13. **Whether `ANTHROPIC_API_KEY` in the environment outranks `CLAUDE_CODE_OAUTH_TOKEN` for a bg worker** — KB 02 says yes for `-p`; not verified for bg workers [UNKNOWN].
14. **Docs version-history cutoff**: agent view history listed up to v2.1.331; we run 2.1.336. Features in `--help` match the docs, but anything after 2.1.331 is unconfirmed [UNKNOWN].
15. **The `errors.md` troubleshooting page (linked from agent view) was not read** — background-service start failures and `EACCES` on npm installs are documented there [UNKNOWN content].

---

## 8. Sources

- https://code.claude.com/docs/en/agent-view.md — background sessions, supervisor, state paths, limitations, version history
- https://code.claude.com/docs/en/sessions.md — resume of running bg sessions, `-p` vs bg, transcript locations
- https://code.claude.com/docs/en/claude-code-on-the-web.md — cloud sessions, `--cloud`, `--teleport`, limitations
- https://code.claude.com/docs/en/self-hosted-environments.md — environments, runners, lifecycle, network
- https://code.claude.com/docs/en/remote-control.md — Remote Control server mode and limits
- https://code.claude.com/docs/en/headless.md — `-p`, SIGTERM exit 143, background tasks at exit, `--bare`
- https://code.claude.com/docs/en/cli-reference.md — flag and command rows
- `claude --help`, `claude agents --help`, `claude attach --help`, `claude logs --help`, `claude stop --help`, `claude kill --help`, `claude rm --help`, `claude respawn --help`, `claude daemon --help`, `claude remote-control --help` — all run on 2.1.336, help only
