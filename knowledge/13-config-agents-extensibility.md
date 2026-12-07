# 13 — config, agents & extensibility surface (DRAFT)

Scope: subagents, `claude mcp`, hooks (full event list, `-p` status), isolation flags, extensibility
(skills, commands, output styles, workflows, CLAUDE.md), and the operator subcommands.
Claude Code 2.1.336. Written 2026-12-04. Extends 03, 06, 07; does not restate them.

## Tags

- `[DOC <url>]` — official docs, read via WebFetch on 2026-12-04. Several pages were long and only the first ~100-300k characters were read; a fetch summary is a summary, not a quote, unless marked "verbatim".
- `[HELP]` — `claude --help` / `claude <cmd> --help` output of the installed 2.1.336 binary.
- `[RUN]` — a read-only local test on a local workstation that made **no model call** (see "Tests run" at the end).
- `[BIN]` — a string-level check of the installed binary. Proves a name exists; proves nothing about behavior.
- `[UNKNOWN]` — not established. Needs an empirical test before a server relies on it.

Doc base: `https://code.claude.com/docs/en/`, cited below as `docs/en/<page>`.

---

## 1. Facts that matter most on an unattended multi-account server

1. **`--bare` breaks OAuth-token auth.** Under `--bare`, Claude Code "never reads OAuth credentials or the system keychain". Anthropic auth is "strictly `ANTHROPIC_API_KEY` or `apiKeyHelper` via `--settings`" [DOC docs/en/headless] [HELP].
   [RUN] With an empty `CLAUDE_CONFIG_DIR` and `CLAUDE_CODE_OAUTH_TOKEN` set to a bogus token: `claude --bare auth status` reported `loggedIn:false, authMethod:none`. The same environment without `--bare` reported `loggedIn:true, authMethod:oauth_token`.
   **Consequence:** the token-in-settings-`env` pattern (02, 05) cannot authenticate a `--bare` run. Do not combine `--bare` with `CLAUDE_CODE_OAUTH_TOKEN`. The bare-compatible auth path is `ANTHROPIC_API_KEY` or an `apiKeyHelper` passed via `--settings`. The 02 pattern stays valid for non-bare runs.
2. **`-p` runs project hooks, project `.mcp.json`, and project `env` / `apiKeyHelper` even in a folder nobody trusted.** [DOC docs/en/permissions], "What runs before you trust a folder", `claude -p` column: settings-file hooks "Used"; `.mcp.json` servers "Connected without asking, approved or not"; `env` and `apiKeyHelper` "Used". A project `permissions.allow` and `additionalDirectories` are **not** used in an untrusted `-p` run. For a repo you did not write, use `--setting-sources user`, `--bare`, or `--settings '{"disableAllHooks":true}'` [DOC docs/en/permissions].
3. **Background work at exit is cut at 10 minutes.** Under `-p` the run waits for background commands, background subagents, Monitor watches, and self-paced `/loop` wakeups, capped at 10 minutes by default (`CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS`; `0` = no cap). Work still running at the cap is stopped and its partial result is dropped [DOC docs/en/headless].
4. **SIGTERM is not a clean stop.** `claude -p` exits 143 on SIGTERM. The in-progress turn is left unfinished with no result recorded, Bash process trees are killed, and only `SessionEnd` hooks run. SIGINT (or the SDK's `interrupt()`) ends the turn cleanly [DOC docs/en/headless]. This matters for the supervisor's restart logic (see 05).
5. **Subagents spend the same account limits.** Subagent requests "count toward the same usage limits as your main conversation" [DOC docs/en/sub-agents]. The doc gives no multiplier. Each subagent has its own context window. `--max-budget-usd` counts subagent spend; once the cap is reached, new subagents fail with `Budget limit reached` and running background subagents are stopped [HELP] [DOC docs/en/cli-reference].
6. **`SessionEnd` hooks get a 1.5 s budget by default.** "`SessionEnd` hooks share a 1.5-second budget; if your settings set a longer per-hook `timeout`, Claude Code raises the budget to match, up to 60 seconds" [DOC docs/en/hooks]. Put cleanup that must finish behind an explicit `timeout`.
7. **Resumed conversations keep their original system prompt.** `--system-prompt-snapshot` defaults to `on` (except under `--bare` outside cloud/background sessions). A resume sends the recorded prompt even if the launch passes different text, until compaction. Pass `--system-prompt-snapshot off` if a supervisor edits `--append-system-prompt` text across resumes [HELP] [DOC docs/en/cli-reference].
8. **`claude purge` also deletes the project's MCP entries and trust.** It removes "the project's entry in `~/.claude.json` (trust, history, MCP servers)" [DOC docs/en/claude-directory] (dry-run example). Always run `--dry-run` first.
9. **Settings errors are silent in `-p` JSON mode** (03 / M1, M3). `claude doctor` is the detector. [RUN] In a throwaway project with `{"cleanupPeriodDays":"notanumber"}`, `claude doctor` reported "Invalid settings … cleanupPeriodDays: Expected number, but received string". `claude --setting-sources user doctor` did not read that project file.

---

## 2. Subagents

### Definitions and precedence
- Subagent files are Markdown with YAML frontmatter; the body is the system prompt. Only `name` and `description` are required. Unknown fields are silently ignored [DOC docs/en/sub-agents].
- Scope precedence, highest first [DOC docs/en/sub-agents]: managed settings, then the `--agents` flag (session), then `.claude/agents/` (project), then `~/.claude/agents/` (user), then plugin `agents/`. A name clash resolves to the higher one.
- `--agents <json-or-file>`: a JSON object, or with `-p` a path to a JSON file (file form needs v2.1.281+). An invalid value makes the CLI exit at startup [HELP]. Example [HELP]:
  `claude --agents '{"reviewer":{"description":"Reviews code","prompt":"You are a code reviewer"}}'`
- `--agent <name>` sets the session's agent for this run and overrides the `agent` setting [HELP]. The `agent` settings key starts sessions as a named subagent [DOC docs/en/settings-reference] (key index).
- `--append-subagent-system-prompt` / `--append-subagent-system-prompt-file` add text to every subagent's system prompt, **only with `-p`** [HELP]. The file form needs v2.1.261+; the two cannot be combined.
- `--bare` still loads `--agents` definitions [DOC docs/en/headless] (bare loading table), and skips `.claude/agents/` auto-discovery [DOC docs/en/headless].

### Frontmatter fields [DOC docs/en/sub-agents] (fetched table)
`name`, `description`, `tools`, `disallowedTools`, `model` (`sonnet` / `opus` / `haiku` / `fable` / full ID / `inherit`), `permissionMode`, `maxTurns`, `autoCompactWindow` (minimum 100000), `skills`, `mcpServers`, `hooks`, `memory` (`user` / `project` / `local`), `background`, `omitClaudeMd`, `effort`, `isolation` (`worktree`), `color`, `initialPrompt`, `experimental` (only `cacheTtl` documented). `mcpServers`, `hooks`, and `permissionMode` are ignored for plugin subagents. The `--agents` JSON takes the same fields; `color` and `experimental` are ignored there.

### `-p` behavior of subagents — ✅ VERIFIED (t12, 2.1.337)

A `--agents '{"minihaiku":{...,"model":"haiku"}}'` subagent, invoked from a sonnet parent under `-p`:

- **Per-subagent `model` is honored** — the parent ran on `claude-sonnet-5-5`, the subagent on
  `claude-haiku-5-5`. **Server consequence:** you can route subagent load to a *different model*, i.e. onto a
  different model's weekly limit — a real lever for limit survival (offload heavy fan-out to haiku while the
  main seat stays on sonnet/opus).
- **Spawn tool is `Agent`** (not "Task") in this build.
- **Stream surfacing under `-p`:** the main stream shows the `Agent` tool_use, then `system` events
  `task_started` / `task_updated` / `task_notification`, then the subagent's **result as a `user` event with
  `parent_tool_use_id`** set. The subagent's own internal turns and model are **NOT** in the main stream.
- **On-disk audit trail:** each subagent gets its own transcript at
  `projects/<cwd-slug>/<session-id>/subagents/agent-<id>.jsonl` — that's where to read a subagent's model,
  tokens, and turns (the only place its model is observable).
- "`claude -p` and the Agent SDK: Claude can wait, on its own judgment or when you ask" [DOC docs/en/sub-agents]. The run stays open until each background subagent finishes or the 10-minute cap ends the wait [DOC docs/en/headless].
- A foreground long command can move to background at its timeout, and a `-p` run can then exit 0 before it finishes. Raise `BASH_DEFAULT_TIMEOUT_MS` [DOC docs/en/headless].
- Subagent transcripts live in `projects/<project>/<session>/subagents/` and age out with the parent [DOC docs/en/claude-directory].
- A repo's project subagent frontmatter hooks and inline `mcpServers` are **not used** in an untrusted `-p` run [DOC docs/en/permissions].
- [UNKNOWN] What happens to a background subagent still running when a top-level `-p` run hits the wait cap. The doc covers the nested case only.
- [UNKNOWN] The per-subagent usage multiplier. The doc gives none.

**`isolation:"worktree"` runs the subagent in a real, separate git worktree — ✅ VERIFIED (t19, 2.1.337).**
A subagent defined with `"isolation":"worktree"`, delegated to from a `-p` parent in a git repo:
- **A git worktree is actually created** — `git worktree list` went 1 → 2. It lives at
  **`<repo>/.claude/worktrees/agent-<id>/`** on a dedicated branch **`worktree-agent-<id>`** (same base commit).
- **The subagent's filesystem writes are isolated to that worktree.** The file it created (`ZZWT19.txt`) landed in
  `.claude/worktrees/agent-<id>/` and was **absent from the main working tree** — the parent's checkout is untouched.
- **The worktree persists when it has uncommitted changes** (`after_wt=2` after the run). An unchanged worktree is
  auto-cleaned; one with a diff is left for you to inspect/merge. (Matches the Agent-tool `isolation:"worktree"`
  contract.) Clean up stale ones with `git worktree remove`.
- **Server use:** this is the safe way to fan out risky or parallel subagent edits — each gets its own branch+worktree,
  so concurrent subagents don't collide in the main tree. Just reap leftover worktrees under `.claude/worktrees/`.

---

## 3. `claude mcp` (transports, scopes, headless)

Subcommands [HELP]: `add`, `add-from-claude-desktop` (Mac/WSL), `add-json` (stdio / SSE / HTTP / WebSocket; `-` reads stdin), `get`, `list`, `login` (OAuth for HTTP/SSE or a claude.ai connector), `logout`, `remove`, `reset-project-choices`, `serve`.

- Transports for `claude mcp add`: `-t stdio` (default), `sse`, `http` [HELP]. Scopes `-s local` (default), `user`, `project` [HELP]. `--web` adds the server as a claude.ai connector instead (needs a claude.ai sign-in on a paid plan) [HELP].
  - `claude mcp add --transport http sentry https://mcp.sentry.dev/mcp` [HELP]
  - `claude mcp add my-server -e API_KEY=xxx -- node ./my-server.js` [HELP]
- Where it lands: personal servers live in `~/.claude.json`; project servers in repo-root `.mcp.json` under `mcpServers` [DOC docs/en/claude-directory] [DOC docs/en/debug-your-config]. `settings.json` does **not** read an `mcpServers` key [DOC docs/en/debug-your-config].
- `claude mcp list` and `claude mcp get` **health-check approved servers**, which means starting them [HELP]. On a box with heavy browser MCPs, do not run `mcp list` casually. Unapproved `.mcp.json` servers show "Pending approval" and are not connected [HELP].
- A dismissed project-approval prompt leaves the server disabled; `claude mcp reset-project-choices` re-asks for every project server [DOC docs/en/debug-your-config] [HELP].
- The `enableAllProjectMcpServers` setting approves every project `.mcp.json` server without a prompt [DOC docs/en/settings-reference] (key index).
- Headless: `--mcp-config <json-or-file...>` with `--strict-mcp-config` loads only those servers [HELP]. With `-p`, Claude waits up to `MCP_TIMEOUT` (30 s default) for pending servers [HELP] [DOC docs/en/headless]. An entry that fails validation is skipped; in JSON mode nothing is printed, so check `mcp_server_errors` in stream-json `system/init` [DOC docs/en/headless].
- `claude mcp serve` starts Claude Code itself as an MCP server [HELP]. Not needed for a single-server job.
- [UNKNOWN] Whether `--strict-mcp-config` also suppresses plugin-bundled MCP servers under `-p`. Verify on a box with a plugin.

---

## 4. Hooks

### 4a. Complete event list (34) with `-p` status

Source: [DOC docs/en/hooks] (events table, fetched) and [BIN] (all 34 names present as string literals in `/home/appuser/.local/share/claude/versions/2.1.336`).

"Blocks" = can stop or change the action (exit 2 or a JSON decision).

Status legend:
- **DOC**: the doc says so for `-p`, or a `-p`-specific statement is directly tied to it.
- **inferred**: on the path a `-p` run takes, but no statement either way. Verify.
- **UNKNOWN**: no basis either way.

| # | Event | Fires when [DOC docs/en/hooks] | Blocks | Matcher | `-p` status |
|---|---|---|---|---|---|
| 1 | `SessionStart` | session begins or resumes | no | `startup`, `resume`, `clear`, `compact`, `fork` | **DOC**: runs. Its hook events stream as `hook_started` / `hook_progress` / `hook_response` [DOC docs/en/headless] |
| 2 | `Setup` | `--init-only`; or `--init` / `--maintenance` with `-p` | no | `init`, `maintenance` | **DOC** fires only with those flags. **Conflict:** `--init` and `--maintenance` do not appear in `claude --help` for 2.1.336 [HELP]. UNKNOWN until tested |
| 3 | `UserPromptSubmit` | prompt submitted, before processing; also on turns Claude starts itself | yes | none | inferred (the `-p` prompt is a submitted prompt) |
| 4 | `UserPromptExpansion` | a typed command expands to a prompt | yes | command name | UNKNOWN |
| 5 | `PreSkillShellCommand` | before a skill's injected shell command runs | yes (command only) | `Bash`, `PowerShell` | UNKNOWN |
| 6 | `PreToolUse` | before a tool call | yes | tool name | **DOC**: runs. `permissionDecision: "defer"` "requires non-interactive mode with the `-p` flag" [DOC docs/en/hooks] |
| 7 | `PermissionRequest` | tool call needs a permission decision | yes (decision object) | tool name | **DOC**: the mechanism that approves calls in a `-p` run with no permission host [DOC docs/en/headless] |
| 8 | `PermissionDenied` | auto mode denies a call | no (`retry: true` lets model retry) | tool name | UNKNOWN |
| 9 | `PostToolUse` | after a tool call succeeds | feedback via `decision: "block"` | tool name | inferred |
| 10 | `PostToolUseFailure` | after a tool call fails | as PostToolUse | tool name | inferred |
| 11 | `PostToolBatch` | after a parallel tool batch resolves, before next model call | yes (stops loop) | none | UNKNOWN |
| 12 | `Notification` | notification sent (e.g. `permission_prompt`, `idle_prompt`) | no | notification type | UNKNOWN. `--include-hook-events` never emits `hook_started` for it [HELP] |
| 13 | `MessageDisplay` | assistant text displayed | no (display-only) | none | **DOC**: "In non-interactive runs, including ... `claude -p`, MessageDisplay runs once per assistant message" [DOC docs/en/hooks] |
| 14 | `SubagentStart` | subagent spawned | no | agent type | inferred |
| 15 | `SubagentStop` | subagent finishes | yes (keeps it going) | agent type | inferred. Input has `agent_id`, `agent_type`, `last_assistant_message` [DOC docs/en/hooks] |
| 16 | `TaskCreated` | `TaskCreate` runs | yes (rolls back) | none | UNKNOWN |
| 17 | `TaskCompleted` | task marked complete | yes | none | UNKNOWN |
| 18 | `Stop` | Claude finishes responding | yes (continues) | none | inferred. `continue: false` ends the turn [DOC docs/en/hooks] |
| 19 | `StopFailure` | turn ends due to an API error | no | error type | UNKNOWN |
| 20 | `TeammateIdle` | agent-team teammate about to go idle | yes | none | UNKNOWN |
| 21 | `InstructionsLoaded` | CLAUDE.md or `.claude/rules/*.md` loads | no | load reason | UNKNOWN |
| 22 | `ConfigChange` | a config file changes during a session | yes, except `policy_settings` | config source | UNKNOWN; rare in `-p` |
| 23 | `CwdChanged` | working directory changes | no | none | UNKNOWN |
| 24 | `DirectoryAdded` | `/add-dir` or SDK `register_repo_root` mid-session | no | `slash_command`, `register_repo_root` | UNKNOWN |
| 25 | `FileChanged` | watched file changes on disk | no | literal filenames | UNKNOWN |
| 26 | `WorktreeCreate` | worktree created (replaces default git behavior) | yes (non-zero exit fails) | none | UNKNOWN |
| 27 | `WorktreeRemove` | hook-created worktree removed | non-zero exit fails removal if dir remains | none | UNKNOWN |
| 28 | `PreCompact` | before compaction | yes (exit 2 blocks) | `manual`, `auto` | UNKNOWN. No `hook_started` under `--include-hook-events` [HELP] |
| 29 | `PostCompact` | after compaction | no | `manual`, `auto` | UNKNOWN (same [HELP] note) |
| 30 | `PreModelSwitch` | before a requested model switch applies | yes | canonical model name | UNKNOWN |
| 31 | `PostModelSwitch` | after the model changes | no | canonical model name | UNKNOWN |
| 32 | `Elicitation` | MCP server requests user input during a tool call | yes (declines) | MCP server name | **DOC**: `-p` cancels unanswered MCP elicitations unless an `Elicitation` hook answers [DOC docs/en/headless] |
| 33 | `ElicitationResult` | after a user answers an elicitation | yes (becomes decline) | MCP server name | inferred from 32 |
| 34 | `SessionEnd` | session terminates | no (stderr to user only) | `clear`, `resume`, `logout`, `prompt_input_exit`, `other` | **DOC**: runs on SIGTERM, and is the only hook that runs during SIGTERM shutdown [DOC docs/en/headless]. 1.5 s default budget |

No-decision-control events per the doc's summary table: `SessionStart`, `SubagentStart`, and `PostModelSwitch` can add `additionalContext`; `Setup`, `Notification`, `SessionEnd`, `PostCompact`, `InstructionsLoaded`, `StopFailure`, `CwdChanged`, `DirectoryAdded`, `FileChanged` have no decision control [DOC docs/en/hooks].

### 4b. Hook config, types, matching, timeouts
- Hooks live under `hooks` in `settings.json` (user, project, local, managed) or in a plugin's `hooks/hooks.json`. A standalone hooks file at project or user level is **not** read [DOC docs/en/debug-your-config].
- Hook types [DOC docs/en/settings-reference] [DOC docs/en/hooks]: `command`, `http`, `mcp_tool`, `prompt`, `agent` (agent hooks "experimental and may change").
- Matchers [DOC docs/en/hooks]: `"*"`, `""`, or omitted = everything. Letters, digits, `_`, `-`, space, `,`, `|` = exact-name list. Any other character makes it a JavaScript regex (e.g. `mcp__memory__.*`). A `,` separator equals `|` on v2.1.191+ [DOC docs/en/debug-your-config]. Matching is case-sensitive. A `matcher` that is a JSON array is an invalid setting [DOC docs/en/debug-your-config].
- `if` on tool events uses permission-rule syntax, e.g. `"Bash(git *)"` [DOC docs/en/hooks].
- Common stdin fields [DOC docs/en/hooks]: `session_id`, `transcript_path`, `cwd`, `permission_mode`, `hook_event_name`. `scratchpad_dir` is also passed [DOC docs/en/claude-directory]. `SessionStart` adds `source` (`startup` / `resume` / `clear` / `compact` / `fork`), optional `model`, `agent_type`, `session_title`.
- Exit codes [DOC docs/en/hooks]: exit 2 blocks on events that can block, and stderr becomes the block message. On non-blocking events stderr goes to the user only. `Notification` ignores exit code and stderr.
- Timeouts [DOC docs/en/hooks]: default 600 s for `command`, `http`, `mcp_tool`; 30 s for `prompt`; 60 s for `agent`; 30 s on `UserPromptSubmit`, `PreModelSwitch`, `PostModelSwitch`; 10 s on `MessageDisplay`; SessionEnd budget as in §1.6. A timed-out command hook is cancelled and its output discarded. On `PreToolUse`, a timed-out hook does **not** block the call.
- Background hooks [DOC docs/en/hooks]: `async: true` runs without blocking; `asyncRewake: true` wakes Claude on exit 2. If a hook prints an allow and then starts a background process without redirecting its stdio, the tool call is blocked.

### 4c. Hook switches (server-relevant)
- `disableAllHooks: true` in any settings file turns hooks off. A project file can set it back to `false`. Managed-policy hooks can only be disabled by `disableAllHooks` at the managed level [DOC docs/en/hooks]. `--settings '{"disableAllHooks": true}'` takes precedence over project and local settings for one run [DOC docs/en/hooks].
- `allowManagedHooksOnly` (managed settings): user, project, local, and plugin hooks are blocked; hooks of force-enabled plugins are exempt [DOC docs/en/hooks].
- `allowedHttpHookUrls` and `httpHookAllowedEnvVars` restrict HTTP hooks [DOC docs/en/hooks].
- `--bare` skips hooks from settings and from installed plugins. Managed-plugin hooks are unaffected [HELP]. Hooks passed via `--settings` and plugin hooks loaded via `--plugin-dir` also do not run under `--bare` [DOC docs/en/headless].
- `--safe-mode` disables settings and plugin hooks; managed hooks and hooks of force-enabled plugins stay on [DOC docs/en/debug-your-config].

### 4d. `--include-hook-events` (stream-json only)
[HELP] [DOC docs/en/headless]. `SessionStart` and `Setup` hook events are always included. `Notification`, `SessionEnd`, `PreCompact`, and `PostCompact` never produce `hook_started`. They produce `hook_progress` only for a command hook running more than 1 s, and `hook_response` only for a background hook.

---

## 5. Isolation and troubleshooting modes

Flags are [HELP]. Effects cite the doc where one exists.

| Flag | Disables / limits | Still runs | Notes |
|---|---|---|---|
| `--bare` | Hooks from settings, plugins, `--settings`, and `--plugin-dir`; CLAUDE.md auto-discovery; auto memory; `.claude` skills/commands/agents auto-discovery; `.mcp.json` servers; plugin sync; LSP; keychain/OAuth reads; background tasks; system reminders | Bash, file read/edit tools; settings files and their permission rules; explicit `--mcp-config`, `--agents`, `--plugin-dir`, `--add-dir`; `--append-system-prompt`, `--settings`. Sets `CLAUDE_CODE_SIMPLE=1` | Auth = `ANTHROPIC_API_KEY` or `apiKeyHelper` via `--settings` only (§1.1). Third-party providers use their own creds [DOC docs/en/headless]. The doc says bare "will become the default for `-p` in a future release" [DOC docs/en/headless]. No session sweep runs in bare [DOC docs/en/claude-directory]. **Conflict RESOLVED (✅ t13, 2.1.337):** `--bare` **does** populate a `skills` list in `system/init` — but only the **built-in** skills (19), and it **drops auto-discovered `.claude/skills/`** skills (a custom user skill `zzmarker` present non-bare was absent in bare; `schedule` also dropped). So the model still gets a skill list in bare, just without the `.claude` auto-discovered ones — reconciling the two docs. (The "`/skill-name` still resolves" half couldn't be exercised: bare ignores OAuth (M8) → 401, so a real turn needs `ANTHROPIC_API_KEY`.) |
| `--safe-mode` | CLAUDE.md, skills, plugins, hooks, MCP servers, custom commands/agents, output styles, workflows, themes, keybindings, auto memory, LSP, statusline, file-suggestion [DOC docs/en/debug-your-config] | Auth, model selection, built-in tools, permissions. Managed policy and managed hooks stay on. Sets `CLAUDE_CODE_SAFE_MODE=1` | For troubleshooting. [RUN] `claude --safe-mode doctor` in a throwaway project still flagged the project `settings.json` as invalid. **✅ VERIFIED t17b (2.1.337):** safe-mode disables **user customizations but keeps built-ins** — a custom config-dir skill (`zzcustom17`) present normally (21 skills) was **gone** under safe-mode (20 built-in skills remained); the **auto-memory path was dropped**. `permissionMode` still read from settings as `bypassPermissions` (settings keys like `permissions` **do** still apply — safe-mode keeps "permissions work normally"), and the OAuth token in settings `env` still authenticated. So "skills/plugins disabled" means **user/project** ones; built-ins stay on. |
| `--restricted` | Built-in code-running tools (Bash, PowerShell, etc.) and WebFetch unless named in `--tools`; ignores user/project/local settings; confines file tools to working dirs (including `--add-dir`); refuses `bypassPermissions` and new cloud sessions; no plugin language servers | Managed settings and `--settings`. Hooks, plugins, and MCP servers passed by flag can still run commands. Add `--strict-mcp-config` to skip MCP too | Requires v2.1.248+. Aimed at evaluation harnesses [HELP] [DOC docs/en/cli-reference]. **✅ VERIFIED t17a (2.1.337):** forces `permissionMode=default` (the settings' `bypassPermissions` is **ignored** — settings files are dropped); `--restricted --permission-mode bypassPermissions` is **refused**: exit 1, `Error: bypassPermissions not supported in restricted mode`. `Bash`+`WebFetch` (and `Cron*`/`Monitor`) removed from `system/init.tools`; **`Glob`/`Grep` appear** (they aren't in the normal list). Because settings files are ignored, the OAuth token in settings `env` is dropped — **auth must come from the process env** (`CLAUDE_CODE_OAUTH_TOKEN` as a real env var worked, `is_error:false`). Built-in skills (20) + built-in plugins (6) still load. |
| `--setting-sources user,project,local` | Scopes left out are not read | Managed settings always apply [DOC docs/en/debug-your-config] | `--setting-sources user` turns off project `.claude/settings.json`, project CLAUDE.md, and `.mcp.json` [DOC docs/en/debug-your-config]. [RUN] doctor did not read a broken project settings file under `--setting-sources user`. [UNKNOWN] whether `--setting-sources project` alone drops user settings |
| `--disable-slash-commands` | All skills and commands [HELP] | Hooks, MCP, CLAUDE.md: not stated | Narrower than `--safe-mode` |
| `--system-prompt` / `--system-prompt-file` | Replaces the whole default system prompt | n/a | A replaced prompt also starts `-p` without the git-status snapshot [DOC docs/en/headless] |
| `--append-system-prompt` / `-file` | Nothing; appends text | Everything | Combinable with the replace flags (v2.1.283+) [DOC docs/en/cli-reference] |
| `--system-prompt-snapshot on\|off` | `on` (default outside bare): prompt recorded on first request, reused on resume. `off`: rebuilt every request | n/a | See §1.7 |
| `--add-dir <dirs...>` | Nothing; grants file read/edit access | Most `.claude/` config from those dirs is **not** discovered [DOC docs/en/cli-reference]. Persist via `permissions.additionalDirectories` | [UNKNOWN] which CLAUDE.md files in an `--add-dir` directory load when not bare (the `--bare` help says "--add-dir (CLAUDE.md dirs)") |
| `--exclude-dynamic-system-prompt-sections` | Moves cwd, env info, memory paths, git status from the system prompt into the first user message | n/a | Improves cache reuse across users and machines. Ignored with `--system-prompt(-file)` [DOC docs/en/cli-reference]. Use for multi-user `-p` |
| `--include-hook-events` | n/a | n/a | Needs `--output-format stream-json` [HELP] |
| `--strict-mcp-config` | Ignores all MCP sources except `--mcp-config` | n/a | [HELP] |
| `--permission-prompts none` | Anything that would prompt is denied; prompt-needing tools removed | Permission rules and `PermissionRequest` hooks still decide first | One run only; standing default is `permissions.denyInsteadOfPrompting` [DOC docs/en/headless] (06 covers this) |

> **⚠️ `--tools` is a whole-set ALLOWLIST, not additive — in every mode (✅ VERIFIED t17c, 2.1.337).**
> `--tools Read --tools Write` in a **normal** (non-restricted) run yielded `system/init.tools` = **exactly
> `{Read, Write}`** — all ~25 other built-in tools stripped. Same under `--restricted`: `--tools Bash --tools WebFetch`
> → exactly `{Bash, WebFetch}`, no `Read`/`Write`/`Edit`. So `--tools Bash` does **not** "add Bash back" to the
> defaults (as the `--restricted` help wording "unless `--tools` names them" might suggest) — it **replaces the entire
> tool set** with just what you list. If you pass `--tools`, enumerate every tool the agent needs.

---

## 6. Extensibility a server operator should know exists

- **Skills** [DOC docs/en/claude-directory]: `.claude/skills/<name>/SKILL.md` (project) and `~/.claude/skills/` (user). **✅ VERIFIED (t09, 2.1.337):** under a plain `claude -p` a user/project skill is both (a) **offered to the model** — it appears in the `system/init` `skills` list and the model will invoke it on a matching natural-language prompt via a **`Skill` tool_use** (`{"skill":"<name>"}`), and (b) **invocable explicitly** by passing `/<name>` as the `-p` prompt, which **expands inline with NO `Skill` tool_use** but still runs the skill. Both paths produced the skill's exact output. So model-discovery AND `/name` invocation both work headless (non-bare). Skills from MCP servers do not [DOC docs/en/headless]. Frontmatter includes `disable-model-invocation`, `user-invocable`, `allowed-tools`, `hooks`, `context`, `agent`, `paths`, `shell` [DOC docs/en/claude-directory]. `disableSkillShellExecution` stops skills and commands running inline shell [DOC docs/en/settings-reference] (key index). [UNKNOWN] project-vs-user precedence for same-named skills.
- **Slash commands** [DOC docs/en/claude-directory]: `.claude/commands/*.md` (legacy single-file form; skills are preferred). Terminal-only built-ins (e.g. `/login`) are unavailable in `-p`. `/model sonnet`, `/effort`, `/output-style <style>`, and `/config key=value` take arguments in `-p` [DOC docs/en/headless].
- **Output styles** [DOC docs/en/claude-directory]: `.claude/output-styles/*.md` and `~/.claude/output-styles/*.md`, read at startup (restart to pick up edits). Selected with the `outputStyle` setting. Frontmatter: `name`, `description`, `keep-coding-instructions`, `force-for-plugin`. A project style wins over a user style of the same name. Only relevant if a server wants a non-default persona. [UNKNOWN] whether `--bare` suppresses output styles.
- **Workflows** [DOC docs/en/claude-directory]: `.claude/workflows/*.js` and `~/.claude/workflows/*.js`, loaded at startup "when workflows are on"; each saved workflow runs as `/<name>`. [UNKNOWN] how "workflows on" is gated in a headless install.
- **Keybindings** [DOC docs/en/claude-directory]: `~/.claude/keybindings.json`, interactive CLI only. Irrelevant to a headless server.
- **CLAUDE.md auto-discovery** [DOC docs/en/claude-directory] [DOC docs/en/debug-your-config]:
  - `~/.claude/CLAUDE.md`: every session.
  - Project `CLAUDE.md`, `CLAUDE.local.md` (personal, gitignored), and `.claude/rules/*.md` (rules with `paths:` load on a matching file read or edit).
  - `AGENTS.md` can be read in place of `CLAUDE.md` [DOC docs/en/claude-directory].
  - Subdirectory `CLAUDE.md` files load on demand, not at session start [DOC docs/en/debug-your-config].
  - `claudeMdExcludes` skips specific CLAUDE.md files [DOC docs/en/settings-reference] (key index).
  - Under `--bare` none of the automatic files load. Under `--setting-sources user` the project ones do not [DOC docs/en/headless] [DOC docs/en/debug-your-config].
  - [UNKNOWN] whether parent-directory CLAUDE.md files are walked up to the repo root. Not verified in the pages read.
- **Subagents**: see §2. **Plugins**: `enabledPlugins` and `extraKnownMarketplaces` (see 07). Plugin hooks follow §4.

---

## 7. Operator subcommands

- **`claude doctor`** [HELP]: checks install, PATH, auto-updates, settings validity, and connectivity. Reads settings in the current directory without a trust prompt. It makes HTTP connectivity probes to `api.anthropic.com` and `platform.claude.com`, with no model call [RUN]. [RUN] Output included "Invalid settings" for a malformed file, and a Remote Control note that `setup-token` / `CLAUDE_CODE_OAUTH_TOKEN` tokens are inference-only and need `claude auth login` for Remote Control. Run it after every settings edit (03 / M1, M3).
- **`claude setup-token`** [HELP]: "Set up a long-lived authentication token (requires Claude subscription)". Prints the token without saving it [DOC docs/en/cli-reference]. The `doctor` note above says the result is inference-only.
- **`claude auth`** [HELP]: `login`, `logout`, `status`. `auth status` is a no-model check, safe on a server [RUN] (see §1.1 for the `--bare` result).
- **`claude purge [path]`** [HELP] [DOC docs/en/claude-directory]: deletes a project's transcripts, tasks, debug logs, file-edit history, matching prompt-history lines, and its `~/.claude.json` entry (trust, history, MCP servers). Flags: `--dry-run`, `-y/--yes`, `-i/--interactive`, `--all` (every project; deletes `history.jsonl` outright). Omitting the path opens a picker. It does **not** touch `shell-snapshots/`, `backups/`, the session scratchpad (under the OS temp dir), or heap snapshots [DOC docs/en/claude-directory]. Before v2.1.288 the command was `claude project purge` [DOC docs/en/claude-directory].
- **`claude auto-mode`** [HELP] [DOC docs/en/cli-reference]: `config` (print effective auto-mode config as JSON), `defaults` (print built-in rules; `--label` filters), `critique` ("Get AI feedback on your custom auto mode rules"; it appears to call a model, [UNKNOWN] whether it runs headless), `reset` (removes the `autoMode` section from the **user** settings file; prompts unless `-y`). Managed and `--settings` auto-mode rules still apply after reset.
- **`claude import [codex|gemini|cursor]`** [HELP] [DOC docs/en/cli-reference]: starts an interactive `/import` to bring config from other agents. `--dry-run` previews. `--yes` skips the picker; non-interactive use needs `--yes=<digest>` from the preview. Not available on Bedrock, Vertex, Foundry, or Claude Platform on AWS, and disabled when feature-flag fetching is off. On a server, use `--dry-run` only and review it, because the import writes into `~/.claude`.
- **`claude gateway --config gateway.yaml [--check config]`** [HELP] [DOC docs/en/claude-apps-gateway]: runs the self-hosted enterprise auth and telemetry gateway, for organizations that route Claude Code through Bedrock, Claude Platform on AWS, Google Cloud, or Microsoft Foundry. **Not needed** for a single Linux server on a Claude subscription or API key.
- **`claude agents`** [HELP]: background-session management view. `--json` prints active sessions for scripts and works without a terminal. `--cwd`, `--agent`, `--permission-mode`, `--model`, `--settings`, `--mcp-config` set defaults for dispatched sessions. Opening the interactive view needs a terminal.
- **`claude --bg` / `attach` / `logs` / `stop` / `rm` / `respawn`** [HELP]: background sessions addressed by ID. `--bg` cannot be combined with `-p` [DOC docs/en/cli-reference].
- **`claude mcp` / `claude plugin`**: see §3 and 07.

---

## 7a. Claude Agent SDK (Python) — ✅ VERIFIED (t14, SDK 0.2.190 + CLI 2.1.337)

The Python SDK (`pip install claude-agent-sdk`) is a **typed wrapper over the installed `claude` CLI** — it
shells out to the binary (raises `CLINotFoundError` if absent), so everything proven about the CLI applies to
SDK-built agents.

- **Auth:** works headless on a server **with OAuth and no `ANTHROPIC_API_KEY`** — set `CLAUDE_CONFIG_DIR` to a
  seat whose settings carry the OAuth token and the SDK-spawned CLI uses it. (So the token-pool/rotation and the
  M-series auth findings carry over unchanged.)
- **Entry points:** `query(prompt, options)` (one-shot async generator) and `ClaudeSDKClient` (streaming/interactive);
  `ClaudeAgentOptions(permission_mode=…, cwd=…, mcp_servers=…, …)`; in-process MCP tools via `tool` /
  `create_sdk_mcp_server`; subagents via `AgentDefinition`; a `CanUseTool` permission callback; and session
  management helpers (`list_sessions`, `fork_session`, `get_subagent_messages`, `delete_session`, …).
  (In-process MCP tools, `ClaudeSDKClient` multi-turn, `can_use_tool`, and the `hooks=` gate are now behavior-tested
  — see §7b.)
- **Event model = the CLI's stream-json, typed:** `query()` yields `SystemMessage` (the `init` payload in `.data`)
  → `AssistantMessage` (`.content` blocks: `TextBlock`/`ThinkingBlock`/`ToolUseBlock`) → `RateLimitEvent` →
  `ResultMessage` (`.is_error`). So the rate-limit and cache-topology work (08/10) applies directly.
- **Independent corroboration of the 35-hook enum:** the SDK exports a typed input/output class for the
  undocumented events found in the binary — `PostToolBatchHookSpecificOutput`, `MessageDisplayHookSpecificOutput`,
  `PostToolUseFailureHookInput`, `UserPromptExpansionHookSpecificOutput`, `CwdChangedHookSpecificOutput`,
  `FileChangedHookSpecificOutput`, `PreModelSwitchHookSpecificOutput`, `PermissionRequestHookInput`, etc. Two
  independent sources (binary strings + SDK types) now agree the hook set is the extended 35, not the documented ~9.
- **Operator takeaway:** a server can build agents on the SDK and inherit the exact same auth, limits, cache, and
  hook behavior as the CLI — the SDK adds typing, permission callbacks, and session APIs, not a different runtime.

## 7b. SDK deep surface — ✅ VERIFIED (t15, SDK 0.2.190 + CLI 2.1.337)

All five sub-tests ran headless with OAuth (no API key), on a config clone with
`permissions.defaultMode:bypassPermissions` **stripped** (that key shadows the permission callback — see below).

- **In-process MCP tools work end-to-end (t15a).** `@tool("add_markers", …, {"a":int,"b":int})` +
  `create_sdk_mcp_server("mk","1.0.0",[…])` registered in `ClaudeAgentOptions(mcp_servers={"mk":srv})`, allow-listed
  as `mcp__mk__add_markers` — the model **actually invoked the Python callback** (`calls=1`, args `{a:2024,b:1}`) and
  used its `SUM=2025` return. No subprocess/stdio MCP server needed; the tool runs in your own process.
- **`ClaudeSDKClient` carries context across turns (t15c).** `await c.query(...)` then `c.receive_response()`, twice
  in one `async with`: turn 1 stored codeword "QUETZAL", turn 2 ("what was the codeword?") returned **QUETZAL** — the
  streaming client is a real multi-turn session, not repeated one-shots.
- **`can_use_tool` fires for tools that need approval, NOT for ones already allowed — and headless `-p` default mode
  auto-allows built-ins (t15b, t15e).** This is the subtle one:
  - A **side-effect-free** built-in call (`Bash: echo …`) under `permission_mode="default"` headless: the callback
    was **never consulted** (`callback_saw=[]`) and it **ran**. Confirmed at the CLI layer: plain
    `claude -p --permission-mode default` runs `echo` with `permission_denials:[]`, `is_error:false`. (NB: this is
    *not* a blanket Bash auto-run — a **mutating** command (`touch`/`rm`) or a `Write` is **denied** in the same mode;
    see `knowledge/12` §default-mode risk classifier (t16f). The callback is skipped only for the ops the mode
    auto-allows.)
  - An **MCP tool not in `allowed_tools`** (`mcp__mk2__mul`) under the same default mode: the callback **was**
    consulted (`saw=['mcp__mk2__mul']`) and returning `PermissionResultDeny` **blocked execution** (`exec=0`). So
    `can_use_tool` is live headless — but only on the tools the CLI would otherwise stop to ask about (MCP tools,
    tools outside the allow-set), never on built-ins that default mode already green-lights.
  - The SDK emits a `CanUseToolShadowedWarning` if you list a whole tool in `allowed_tools` while also passing
    `can_use_tool` — the allow entry auto-approves before the callback. **And `settings.json`
    `permissions.defaultMode:bypassPermissions` silently shadows the callback entirely** (every tool auto-approved) —
    a programmatic guard is dead if the seat's settings force bypass. Verify your config doesn't.
- **A `PreToolUse` hook is the reliable headless tool-gate (t15d).** `hooks={"PreToolUse":[HookMatcher(matcher="Bash",
  hooks=[fn])]}` returning `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny",
  "permissionDecisionReason":"…"}}` **blocked Bash** (hook fired, deny reason propagated into the tool_result,
  command never ran). This is what the shadow-warning itself recommends "to gate every tool call" — unlike
  `can_use_tool`, the PreToolUse hook fires on built-ins in default mode too.
- **The SDK's programmable `hooks=` dict accepts only 10 of the 35 events:** PreToolUse, PostToolUse,
  PostToolUseFailure, UserPromptSubmit, Stop, SubagentStop, PreCompact, Notification, SubagentStart,
  PermissionRequest (from the `ClaudeAgentOptions.hooks` type literal). The *enum* is still 35 (the SDK exports typed
  I/O classes for the others), but you can only **register a callback** for these 10 via the SDK.
- **Net gate guidance (headless):** to actually stop a tool from running under the SDK, use a **PreToolUse hook** or a
  **narrowed `allowed_tools`/`disallowed_tools`** — do **not** rely on `can_use_tool` for built-ins, and never assume
  a bypass-mode seat will honor any of them.

---

## 8. Claims needing empirical verification (priority order)

1. **`--bare` with `ANTHROPIC_API_KEY`, and with `apiKeyHelper` in `--settings`**: confirm a real `-p` call succeeds (needs a live key; use a disposable box). The OAuth negative in §1.1 is verified only for `auth status`, not for a `-p` call.
2. **Which hook events run under `-p`.** §4a is DOC-backed for 7 of 34 events. Test with `--include-hook-events --output-format stream-json`. A test that points `ANTHROPIC_BASE_URL` at an unreachable local port would keep requests off Anthropic, but it is still a `-p` run and needs sign-off under the no-API-call rule.
3. **`--init` / `--maintenance` for `Setup`.** Documented, but absent from `claude --help` for 2.1.336. `--version` short-circuits argument parsing, so `--version` probes prove nothing about flag validity [RUN].
4. **Background subagent at the 10-minute `-p` cap.** Does the run exit, kill it, or lose the result? Test with a short `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS`.
5. **`--setting-sources project` without `user`**: does it drop `~/.claude/settings.json`?
6. **`--safe-mode` with valid project settings keys** (`permissions`, `env`): do they still apply?
7. **`--add-dir` CLAUDE.md loading** when not bare.
8. **`--restricted` plus `--mcp-config`**: confirm that flag-passed hooks and MCP servers can still run commands.
9. **`--strict-mcp-config` and plugin-bundled MCP servers** under `-p`.
10. **`--system-prompt-snapshot off`** across two `--resume` runs with different `--append-system-prompt` text.
11. **`claude purge --dry-run` on a test project**: confirm the `~/.claude.json` MCP-entry removal shown in the docs.
12. **Parent-directory CLAUDE.md walk-up**: not verified in the pages read.
13. **`claude auto-mode critique`**: whether it calls a model, and whether it runs headless.

## 9. Cross-file consistency notes

- **02 / 05 (token in settings `env`) vs. `--bare`**: the bare auth rules mean the two cannot be combined. Any future `--bare` recommendation needs this caveat.
- **07 says `--bare` runs no hooks, "not even hooks you pass via `--settings`"**: the headless doc agrees, but `--bare`'s own help says managed-plugin hooks are unaffected. 07 should add that exception.
- **07 says `ConfigChange` "fires on direct settings-file edits, not on managed settings arriving via MDM/console"**: the event table says the event blocks except for `policy_settings`, which is a different statement. Not verified; reword or cite.
- **07 lists `CLAUDE_CODE_STOP_HOOK_BLOCK_CAP`**: not confirmed in any page read in this pass.

## Tests run (read-only; no model call; no MCP servers started; no `~/.claude` edits by me)

- `claude --help` and `claude <subcommand> --help` for doctor, import, purge, auto-mode, setup-token, gateway, agents, mcp, mcp add, plugin [HELP].
- `claude doctor` run from a scratchpad directory [RUN]. It makes connectivity HTTP probes but no model call.
- `claude auth status`, with and without `--bare`, against an empty `CLAUDE_CONFIG_DIR` and a bogus `CLAUDE_CODE_OAUTH_TOKEN` [RUN].
- Settings validation in a throwaway project under default, `--setting-sources user`, and `--safe-mode` [RUN].
- Hook event names grepped in the installed binary [BIN]; all 34 found.
- Flag probes `--init`, `--maintenance`, `--safe-mode`, `--restricted` with `--version`: inconclusive, since `--version` short-circuits and a bogus flag also passes [RUN].
- Not run: any `claude -p` or interactive session; `claude mcp list` / `get` (these health-check servers); `claude purge`; `claude import`; `claude auto-mode reset`.

## Sources (fetched 2026-12-04)

- https://code.claude.com/docs/en/hooks
- https://code.claude.com/docs/en/headless
- https://code.claude.com/docs/en/sub-agents
- https://code.claude.com/docs/en/cli-reference
- https://code.claude.com/docs/en/settings-reference
- https://code.claude.com/docs/en/debug-your-config
- https://code.claude.com/docs/en/claude-directory
- https://code.claude.com/docs/en/permissions
- https://code.claude.com/docs/en/claude-apps-gateway
