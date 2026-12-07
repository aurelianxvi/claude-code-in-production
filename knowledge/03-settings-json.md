# settings.json — schema, locations, precedence

Source: code.claude.com/docs/en/settings + settings-reference (fetched 2026-12-04). Env precedence VERIFIED (test 4).

## Settings files and who they affect

| Scope | File | Affects |
| :- | :- | :- |
| User | `~/.claude/settings.json` (or `$CLAUDE_CONFIG_DIR/settings.json`) | You, every project on this machine |
| Shared project | `<project>/.claude/settings.json` | Everyone in that folder (commit it) |
| Project local | `<project>/.claude/settings.local.json` | You, this project only (auto-gitignored) |
| Managed | `managed-settings.json` / MDM / server-managed | Everyone the org deploys to |

`~/.claude.json` is a 5th file Claude writes for itself (account, MCP servers, per-project trust, `/config` global keys) — don't hand-edit.

## Precedence (highest first)

1. Managed settings  2. Command line (`--settings`)  3. Project local  4. Shared project  5. User.

- **List keys merge** across scopes (e.g. `permissions.allow`, `permissions.deny`, `additionalDirectories`) — each file adds entries.
  Exceptions that take the whole value from one file: `fallbackModel`, `modelPicker`, `availableModels`, `modelSettings`.
- Edits reload live (permissions, hooks, apiKeyHelper) EXCEPT a few read-once-at-start keys: `model`, `effortLevel`,
  `modelSettings`, and removing `blockReadsOutsideWorkingDirectories`.

## Managed settings — how they actually arrive on this build (VERIFIED 2026-12-05)

Verified in a Team org admin console (Primary-owner view), 2026-12-05.
The managed-settings row in the table above is real, but on this Anthropic-served (1p consumer/Team) build the
managed layer is **delivered from the org server, NOT read from a local file**:

- **Where it lives:** claude.ai → Admin settings → Products → **Claude Code → "Managed settings"**. It is literally a
  `settings.json` editor (Upload / Update / Delete). The org owner edits one JSON blob; it is stored server-side and
  pushed to **every member's** Claude Code — CLI, IDE, and Desktop — keyed to the authenticated account's org.
- **What it does:** *"Define permissions, allowed directories and more for your entire organization. This will
  override user and project settings."* Same Claude Code settings schema (code.claude.com/docs/en/settings). UI warns:
  *"Invalid settings may disable Claude Code for your organization."* Marketplace keys `strictKnownMarketplaces` /
  `blockedMarketplaces` set here also gate adding a marketplace from a Git repo in Chat/Cowork/Org settings.
- **Example managed blob:** a minimal managed blob is `{ "channelsEnabled": true }` — that single key is what
  enables the `--channels` MCP-inbound feature org-wide (and why the "Channels" toggle reads "Set by admin").
- **Why the local-file test came back empty (resolves MATRIX #6 / t04):** a `managed-settings.json` dropped at
  `/etc/claude-code/`, `/etc/claude/`, `/Library/Application Support/ClaudeCode/` on the VM had **no effect**, and the
  2.1.337 binary carries **no `managed-settings.json` string**. That is consistent now: this build doesn't read a
  local managed file — it fetches the managed `settings.json` from the org. The classic local-file path in the docs is
  for **self-managed / Bedrock / enterprise-MDM** deployments; it is not the delivery mechanism on the Anthropic-served
  build. Precedence (managed > CLI > project-local > project > user) still holds conceptually; only the **delivery
  channel** differs by deployment.
- **No model restriction at the Team tier:** the Team admin has no model-restriction control. Restricting models
  org-wide is an Enterprise feature or must be expressed through the managed `settings.json` schema fields (the
  binary's "model restrictions of managed settings" strings) — not a Team UI lever.

## env block vs shell env (VERIFIED)

> "When the same variable is set in both your shell and a settings file `env` block, the settings file value applies
> in most sessions. Claude Code writes each `env` entry into the process environment, replacing the shell value."

Test 4: shell `CC_PRECEDENCE_TEST=from_shell_env` + settings `env: {CC_PRECEDENCE_TEST: "from_settings_json"}` →
`printenv` inside the run printed **`from_settings_json`**. So the settings `env` block is authoritative for the
child process. (This is why putting the OAuth token in `env` works regardless of the shell.)

Caveat: some telemetry-export vars in `env` don't take effect from project/local settings; and a few keys never
apply from a shared repo file (Scope column of the settings index says which).

## The server reference settings.json (verified live, redacted)

a reference deployment `~/.claude/settings.json`:

```json
{
  "env": { "CLAUDE_CODE_OAUTH_TOKEN": "sk-ant-oat01-…REDACTED…" },
  "enabledPlugins": {
    "telegram@claude-plugins-official": true,
    "chrome-devtools-mcp@claude-plugins-official": true
  },
  "extraKnownMarketplaces": {
    "claude-plugins-official": { "source": { "source": "github", "repo": "anthropics/claude-plugins-official" } }
  },
  "skipDangerousModePermissionPrompt": true
}
```

Notice what is **not** there: no `permissions.defaultMode`. The server sets bypass per-run via the CLI flag
`--permission-mode bypassPermissions` instead (see next section for why that matters).

## Key schema reference (operator subset)

```jsonc
{
  "$schema": "https://json.schemastore.org/claude-code-settings.json",
  "model": "opus[1m]",                       // alias or full id; see 08-
  "env": { "CLAUDE_CODE_OAUTH_TOKEN": "…", "DISABLE_AUTOUPDATER": "1" },
  "autoUpdatesChannel": "latest",            // or "stable"
  "minimumVersion": "2.1.336",               // refuse downgrades below this
  "cleanupPeriodDays": 365,                  // how long transcripts are kept
  "permissions": {
    "defaultMode": "bypassPermissions",      // SEE WARNING BELOW re: which file
    "allow":  ["Bash(git *)"],
    "deny":   ["AskUserQuestion", "Read(./.env)", "Read(./.env.*)"],
    "ask":    [],
    "additionalDirectories": ["/"],          // extra dirs Claude may read/edit
    "blockReadsOutsideWorkingDirectories": false
  },
  "enabledPlugins": { "telegram@claude-plugins-official": true },
  "extraKnownMarketplaces": { "...": {} },
  "hooks": { /* see 07- */ },
  "skipDangerousModePermissionPrompt": true
}
```

### WARNING: `defaultMode` auto/bypass don't apply from project/local (VERIFIED in docs)

> `"auto"` and `"bypassPermissions"` in `.claude/settings.json` or `.claude/settings.local.json` **don't take
> effect**. Set them in **user** (`~/.claude/settings.json`) or **managed** settings, or pass `--permission-mode`
> for one session. (Before v2.1.257, `bypassPermissions` took effect from any file.)

So on a server, either put `defaultMode` in the **user** settings file, or — cleaner and version-proof — pass
`--permission-mode bypassPermissions` on the `claude -p` command line (what a reference deployment does).

## Per-seat configs on one box: CLAUDE_CONFIG_DIR

Point each seat/account at its own directory; everything (settings, history, creds, login) lives there:

```bash
CLAUDE_CONFIG_DIR=~/.claude/seats/01 claude -p "…"   # a local workstation's per-seat layout
```

`CLAUDE_CONFIG_DIR` cannot be set from project/local settings (user/managed/env only). In a systemd unit set it as
`Environment=CLAUDE_CONFIG_DIR=/home/appuser/.claude/seats/01`.

## Broken settings behavior (VERIFIED — with important divergences)

- Interactive: a "Settings Error" dialog (bad JSON / rejected value) or "Settings Warning" (one bad entry skipped).
- **`-p` runs show NO dialog** and ignore a broken file/entry, continuing with the rest.
- **MISMATCH M1 (verified):** the "stderr lists what didn't load" notice appears **only with `--output-format text`**.
  With **`--output-format json`** (the normal automation mode) a broken file is dropped **silently**: exit 0,
  `is_error:false`, **stderr = 0 bytes** (test SX3b). You get no signal that your token `env` and deny rules just
  vanished for that run.
- **Scope of a drop (verified):**
  - A **wrong value TYPE on a known top-level key** (e.g. `cleanupPeriodDays:"notanumber"`) drops the **ENTIRE
    file** — not just that key (test SX3 / mismatch M3). Bypass/token/deny all lost.
  - **Malformed JSON** (trailing comma, etc.) drops the entire file (test SX2).
  - An **unknown top-level key** is tolerated — ignored, the rest of the file loads (test SX1).
  - A malformed *permission rule* drops only that entry (per docs; not re-tested here).
  → On a server, **validate settings.json with `claude doctor` after every edit** (it reads settings without a trust
  prompt and lists drops). A silent drop is the classic cause of a run that "auths wrong" or "ignores my deny".
  Keep the `$schema` line for editor-side type validation to catch M3 before deploy.
- A corrupt `~/.claude.json` makes a `-p` run exit; Claude backs it up to `~/.claude/backups/`.

## deny-rule blocks and `permission_denials` (NUANCE M4, verified)

A `deny` rule is enforced in every mode (the file is never created), but the `permission_denials` array in the JSON
result only lists tool calls the **model actually attempted** and that were then denied — it reads `1` when the
model tries the command, `0` when the model declines to try it, with identical enforcement. Don't gate automation on
`permission_denials` being non-empty; gate on the actual outcome.
