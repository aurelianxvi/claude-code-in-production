# MCP servers, plugins, hooks on a server

Source: code.claude.com (mcp, headless, hooks, cli-reference), fetched 2026-12-04. MCP-off invocation observed in the
reference deployment supervisor. Hook-in-`-p` behavior per docs.

## MCP servers

### Where MCP config lives
- Project: `<project>/.mcp.json` (needs approval; in `-p` a project `.mcp.json` server connects with no prompt — see below).
- User/global: `~/.claude.json` (written by `claude mcp add …`).
- Per-session: `--mcp-config <file-or-json>` (space-separated for several).

### Managing from the CLI
```bash
claude mcp list                       # status of configured servers
claude mcp get <name>
claude mcp add <name> <cmd> [args...] # stdio
claude mcp add-json <name> '<json>'   # stdio/SSE/HTTP/WebSocket
claude mcp login <name>  --no-browser # OAuth for an HTTP/SSE server over SSH (prints URL to paste back)
claude mcp remove <name>
```

### The server rule: start with ZERO MCP servers, opt in per-run (verified pattern)

`claude -p` connects a project's `.mcp.json` servers and runs its hooks **even in a folder you never trusted**
(no trust dialog in `-p`). That plus heavy browser MCPs is a resource trap. a reference deployment's supervisor defaults
every run to **no servers**:

```bash
claude -p … --strict-mcp-config --mcp-config '{"mcpServers":{}}'
```
and only adds the browser MCPs (playwright, chrome-devtools) when the batch explicitly asks — because they cost
~4.5 GB RAM per run. `--strict-mcp-config` ignores all other MCP sources and uses only what you pass.

- With `-p` + `--mcp-config`, Claude waits for pending servers up to `MCP_TIMEOUT` (default 30s) before turn 1; a
  server with a cached tool list skips the wait and connects on first use.
  - **✅ VERIFIED `MCP_TIMEOUT` bounds the initialize handshake (t20, 2.1.337).** A stdio server that sleeps **5s**
    before answering `initialize`: with `MCP_TIMEOUT=2000` it came back **`status:"failed"`**; with
    `MCP_TIMEOUT=15000` the same server came back **`status:"connected"`**. In **both** cases `result.is_error`
    stayed **false** — a timed-out server does **not** fail the run (same gate as above: check
    `mcp_servers[].status`). So on a server with slow MCP backends, raise `MCP_TIMEOUT` or they silently drop to
    `failed` and the agent loses their tools with no error.
- **✅ VERIFIED HTTP (streamable-http) transport under `-p` (t21, 2.1.337).** A `--mcp-config` entry
  `{"type":"http","url":"http://127.0.0.1:8765/mcp"}` (a FastMCP streamable-HTTP server; default path `/mcp`)
  came up `status:"connected"`, its tool surfaced as **`mcp__httpmini__zzhttp`** in `system/init.tools`, and the
  model **called it and got the result back** (`is_error:false`). So HTTP transport behaves exactly like stdio for
  init reporting, tool naming (`mcp__<server>__<tool>`), and the status gate — the transport type is transparent to
  the agent. (OAuth-protected HTTP servers still [UNVERIFIED] — needs an auth-gated endpoint.)
- **CI gate — use `mcp_servers[].status`, NOT `mcp_server_errors` (✅ VERIFIED, 2.1.337).** In `stream-json` the
  `system/init` event carries both. On this build:
  - `--strict-mcp-config --mcp-config '{"mcpServers":{}}'` → `mcp_servers: []`, `mcp_server_errors: null`.
  - A **healthy** server → `mcp_servers:[{"name":"X","status":"connected","source":"dynamic"}]` and its tools
    appear as `mcp__X__<tool>` in the init `tools` list.
  - A **broken** server (bad command) → `mcp_servers:[{"name":"X","status":"failed","source":"dynamic"}]`,
    **`mcp_server_errors` stays `null`, and the turn still succeeds** (`result.is_error:false`, `subtype:success`).
  - ⇒ A gate keyed on "non-empty `mcp_server_errors`" **never trips** — it's null even on failure. Gate instead on
    **any `mcp_servers[].status != "connected"`** (statuses seen: `connected`, `failed`). A failed MCP server does
    **not** fail the run, so without this check a server silently loses the tools it expected.
- A `-p` run does NOT wait for MCP work left running in the background (remote MCP tasks keep going server-side;
  backgrounded MCP call results are lost). Resume the session to follow a long MCP task; don't one-shot it.

## Plugins

Enabled per config via `enabledPlugins` (+ `extraKnownMarketplaces` to declare the marketplace):

```json
{
  "enabledPlugins": {
    "telegram@claude-plugins-official": true,
    "chrome-devtools-mcp@claude-plugins-official": true
  },
  "extraKnownMarketplaces": {
    "claude-plugins-official": { "source": { "source": "github", "repo": "anthropics/claude-plugins-official" } }
  }
}
```
(Exactly a reference deployment live config.) CLI: `claude plugin list|install|enable|disable|details`.
In `stream-json`, `system/init` carries `plugins` / `plugin_errors` — use to fail CI when a plugin didn't load.

Per-session only (no install): `--plugin-dir <path|.zip>` / `--plugin-url <url>` (repeatable).

### Plugin loading under `-p` (✅ VERIFIED, t10, 2.1.337)

- **6 built-in plugins always load**, even in a bare isolated config, as `path:"builtin"`:
  `cc-plugin-sec-default`, `cc-plugin-agents-md`, `cc-plugin-telemetry`, `cc-plugin-privacy`,
  `cc-plugin-plugin-authoring`, `cc-plugin-verbs`. Config can't remove them; treat them as the floor.
- `--plugin-dir <dir>` **registers a local plugin under `-p`** (`source:"<name>@inline"`) and its contents
  (e.g. a skill) become available — the skill appears in `system/init.skills` and the model will invoke it.
- **Failure behavior (two distinct cases):**
  - **Corrupt manifest** (`.claude-plugin/plugin.json` is invalid JSON) → the plugin is **not loaded**, and
    `plugin_errors` IS populated with a detailed message (`generic-error`, "corrupt manifest file … JSON parse
    error", with `path`). The run still succeeds (`is_error:false`).
  - **Missing manifest** (a `.claude-plugin/` dir with no `plugin.json`) → the plugin **still loads**, named
    after the directory, with **no error** (`plugin_errors:null`). So an empty/non-plugin dir passed to
    `--plugin-dir` silently registers a do-nothing plugin rather than erroring.
- **CI gate for plugins:** `plugin_errors` non-null catches corrupt manifests, but a plugin that failed to load
  does NOT fail the run — so also **presence-check** that each expected plugin name appears in
  `system/init.plugins[]`. (`plugin_errors` is `null`, not `[]`, when clean — same null-not-empty pattern as
  `mcp_server_errors`.)

## Hooks

Hooks are configured in `settings.json` under `hooks`, keyed by event name.

### The full hook-event set — 35 events (✅ VERIFIED, 2.1.337)

The public docs list ~9 hook events. The binary's internal event enum (`Gc`, extracted from the
2.1.337 executable) is **35**. All 35 are accepted in `settings.json` `hooks` **with no validation
warning** — registering every one of them, including the undocumented ones, produced zero
"unknown/invalid event" output (test t02b). The complete list, in binary order:

```
PreToolUse  PostToolUse  PostToolUseFailure  PostToolBatch  Notification
UserPromptSubmit  UserPromptExpansion  SessionStart  SessionEnd  Stop
StopFailure  Interrupt  SubagentStart  SubagentStop  PreCompact  PostCompact
PreModelSwitch  PostModelSwitch  PermissionRequest  PermissionDenied  Setup
TeammateIdle  TaskCreated  TaskCompleted  Elicitation  ElicitationResult
ConfigChange  WorktreeCreate  WorktreeRemove  InstructionsLoaded  CwdChanged
FileChanged  DirectoryAdded  MessageDisplay  PreSkillShellCommand
```

(`PreCompact` carries a trigger reason from a separate enum: `clear` / `resume` / `logout` /
`prompt_input_exit` / `other`.) Most of the 35 are undocumented and fire only on a specific trigger
(a subagent, a model switch, a worktree op, a permission prompt, a skill shell command, etc.).

### Which fire on an ordinary headless `-p` turn — 8 of 35 (✅ VERIFIED, t02b, 2.1.337)

A hook registered on every one of the 35 events, run against a plain `-p` turn (submit a prompt, call
the Bash tool once, stop) in `bypassPermissions`, fired exactly these **8**:

```
SessionStart  UserPromptSubmit  PreToolUse  PostToolUse  PostToolBatch  MessageDisplay  Stop  SessionEnd
```

- `PostToolBatch` and `MessageDisplay` fire on a normal turn but are **not** in the documented set — a
  server that wants a per-tool or per-message hook has two extra real events to use.
- **The baseline fire-set is version-dependent (caught by the drift detector, t02b across 2.1.300→2.1.337).**
  On **2.1.300** the same probe fired **9** — the 8 above **plus `InstructionsLoaded`** (CLAUDE.md/instructions
  loaded on turn start). By **2.1.337** `InstructionsLoaded` **no longer fires on an ordinary turn** (back to 8).
  So a hook relying on `InstructionsLoaded` per-turn worked on 2.1.300 and silently stopped by 2.1.337 — exactly the
  kind of regression `tests/version-delta.py` exists to flag. See `knowledge/CHANGES-BY-VERSION.md`.
- The other 27 did **not** fire here because their trigger was absent, not because they are inert
  under `-p`: no permission prompt (`bypassPermissions` ⇒ no `PermissionRequest`/`PermissionDenied`/
  `Notification`), no subagent (`SubagentStart`/`SubagentStop`), no compaction (`PreCompact`/
  `PostCompact`), no model fallback (`PreModelSwitch`/`PostModelSwitch`), no tool failure
  (`PostToolUseFailure`), no file edit (`FileChanged`), no skill (`PreSkillShellCommand`), etc.
- Operator takeaway: on a server, the reliable per-turn hook points under `-p` are the 8 above.
  Anything keyed to the conditional events needs that condition to occur, and several (subagents,
  compaction, model switch) only arise in longer or resource-constrained runs.

### Conditional events — which fire when their trigger occurs under `-p` (✅ VERIFIED, t02c, 2.1.337)

Same all-35 config, but each turn engineered to hit one trigger:

| Trigger (under `-p`) | Conditional event(s) that fired | Notes |
| :- | :- | :- |
| Spawn a subagent (Task tool) | ✅ `SubagentStart`, `SubagentStop` | Both fire; subagent hooks work headless. |
| A tool call fails (`exit 7`) | ✅ `PostToolUseFailure` | Fires **instead of** `PostToolUse` — on failure you get Failure, not the success event. |
| `/compact` as the prompt | ✅ `PreCompact` | `PostCompact` did **not** fire (near-empty session; no model turn — `UserPromptSubmit`/`Stop` also absent). |
| `Write` a new file | ❌ `FileChanged` did **not** fire | Tool-driven edits fire `PreToolUse`/`PostToolUse`, not `FileChanged` — that event is for watched/external file changes, not Write/Edit. |
| A skill that runs an inline Bash command | ❌ `PreSkillShellCommand` did **not** fire | The skill's command went through the normal Bash tool (`PreToolUse`/`PostToolUse`), not the injected-shell path this event guards. |

So **12 of the 35 are now confirmed to fire under `-p`** (the 8 baseline + `SubagentStart`, `SubagentStop`,
`PostToolUseFailure`, `PreCompact`). The honest negatives above matter: don't wire a server hook to `FileChanged`
expecting it on tool edits, or to `PreSkillShellCommand` expecting it on every skill. Still unconfirmed-firing
(trigger not yet reproduced headless): `PostCompact`, `PreModelSwitch`/`PostModelSwitch`, `PermissionRequest`/
`PermissionDenied` (need a non-bypass prompt path), `Setup`, the Task*/Teammate*/Elicitation*/Worktree*/
Cwd*/Directory*/Interrupt*/StopFailure*/UserPromptExpansion*/InstructionsLoaded/ConfigChange set.

### Hooks in headless mode — the traps

- A plain `claude -p` **does** run hooks from `~/.claude/settings.json` and a project's `.claude/settings.json`
  (and connects `.mcp.json`), even in an untrusted folder.
- **`--bare` runs NO hooks** — not from settings, not from plugins, not even hooks you pass via `--settings`. Don't
  use `--bare` for a run that needs hooks.
- `ConfigChange` fires on direct settings-file edits, not on managed settings arriving via MDM/console.
- `PermissionRequest` / `PreToolUse` hooks can approve or deny tool calls programmatically — this is how you
  auto-approve specific calls in a `dontAsk` / `--permission-prompts none` run without opening it wide.
- Relevant env: `CLAUDE_CODE_STOP_HOOK_BLOCK_CAP` (a local workstation sets `30`) caps how many times a Stop hook can block.

### Server advice
Keep server hooks minimal and fast (a slow `SessionStart`/`Setup` hook delays every run). Prefer letting the
supervisor do orchestration (inbox, posting, re-queue) rather than hooks, as a reference deployment does — easier to
reason about and to restart.
