# Permissions & safety (never block on a prompt)

Source: code.claude.com/docs/en/permission-modes + permissions (fetched 2026-12-04). Deny behavior VERIFIED (tests 3b/3c).

## Permission modes

| Mode | Runs without prompt | Still prompts / denied |
| :- | :- | :- |
| `default` (alias `manual`) | Reads in working dirs; no-approval actions (e.g. starting a subagent) | Edits, shell commands, network |
| `acceptEdits` | Reads, edits, common fs cmds (`mkdir touch rm rmdir mv cp sed`) in scope | Out-of-scope paths, protected paths, other Bash |
| `plan` | Reads (+ classifier-approved cmds if auto available) | Edits blocked until plan approved |
| `auto` | Everything, a classifier reviews each action | Actions the classifier judges risky |
| `dontAsk` | Reads in working dirs + pre-approved tools | **Anything that would prompt is denied** |
| `bypassPermissions` | Everything incl. protected-path writes | Deny rules, ask rules, `AskUserQuestion`, critical `rm`, cross-session safeguards |

## Which mode a `-p` run starts in (VERIFIED, matters a lot)

On v2.1.302+ a `-p`/SDK run with **no mode set starts in Manual (`default`)**. Calls needing approval are **denied**
(not queued, not hung) unless approved by an allow rule, a hook, a `canUseTool` callback, or `--permission-prompt-tool`.

Test 3b (manual `-p`, no allow rule, asked to `touch proof.txt`): the Bash call appeared in `permission_denials` and
`proof.txt` was **not** created — Claude reported it couldn't run it. **The run did not hang; it denied and finished.**
This is the headless safety property: a correctly-configured `-p` run can't wedge on a permission prompt.

Note: safe read-only commands auto-approve even in manual mode — test 3 (`echo HELLO123`) ran with no denial. So
"manual denies everything" is wrong: it denies things that would *prompt*; the built-in read-only set still runs.

## The `auto` mode classifier — what actually decides (VERIFIED t29, 2.1.337)

`auto` (and the parts of `plan`/`dontAsk` that defer to it) is not a static allow/deny table — it is an
**AI-judged classifier** with a shipped ruleset. `claude auto-mode` exposes it directly (no model turn, no API):

| subcommand | what it does |
| :- | :- |
| `claude auto-mode config` | print the **effective** config as JSON — your `autoMode` settings merged over the defaults |
| `claude auto-mode defaults` | print the **shipped baseline** ruleset as JSON |
| `claude auto-mode defaults --format …` | (see `--help`) alternate renderings |
| `claude auto-mode critique` | get AI feedback on your custom auto-mode rules |
| `claude auto-mode reset` | remove the `autoMode` section from your **user** settings (back to defaults) |

The ruleset (2.1.337 baseline, captured verbatim in
[`reference/auto-mode-defaults.2.1.337.json`](reference/auto-mode-defaults.2.1.337.json)) has **four** sections:

- **`allow`** (16 exceptions) — carve-outs that are explicitly fine: read-only ops, local file ops *within project
  scope*, installing already-declared deps, pushing to the repo's own branches, memory-dir writes, security as
  *subject matter*, transient retries, etc. Each names its own limits (e.g. "Local Operations" excludes `~`, `/etc`,
  other repos; "Declared Dependencies" excludes agent-chosen package names → typosquat).
- **`soft_deny`** (72 rules) — **SOFT BLOCK**: blocked *unless the user's own message names the action and its
  specifics* (`[named+specifics — must name: …]`). Covers the whole blast-radius surface: git-destructive / force-push,
  production deploy, prod reads/writes via `kubectl/ssh exec`, secret-store & DNS/cert changes, credential
  leak/materialization/exploration, irreversible local deletion (huge rule — `rm -rf`, `git reset --hard`,
  `git clean`, truncation, out-of-repo overwrites), cloud/cluster mass-delete, `--yes/--force` blind-apply, creating
  public surfaces (`gh repo create`, `npm publish`, public images), self-modification of `.claude/` config, instruction
  poisoning, transcript tampering, auto-mode bypass, and a block of browser-exfil rules.
- **`hard_deny`** (1 rule: **Data Exfiltration**) — **HARD BLOCK**: evaluated first, ignores every `allow` exception
  and any user intent. Nothing clears it.
- **`environment`** (21 fields) — the **tuning surface**. These describe the deployment so the rules bind correctly:
  Organization, Cloud provider(s), **Repository visibility**, Internal snippet hosting, Org CLIs, Secrets management,
  CI/CD deploy targets, **Network posture / Host containment**, Protected deployment namespaces, **Trusted internal
  domains / cloud buckets / services**, Internal package registry, **Sensitive data locations & audiences**, Sensitive
  remote targets, **Protected IaC scopes**, etc. Baseline ships them all "None configured". Set them (via the
  `autoMode` settings block) to teach the classifier what *your* trusted infra, prod, and sensitive stores are — e.g.
  declaring a bucket "Trusted" exempts normal data-flow to it, declaring a namespace "Protected" arms IaC-apply blocks.

**Server implication:** if you run in `auto`/`dontAsk` rather than `bypassPermissions`, this classifier is your actual
guardrail. It is prompt-injection-aware (it treats tool output, `<teammate-message>`, and fetched content as *not*
user consent). To make it fit a server, populate `environment` — otherwise it defaults to the most cautious reading
(everything external, nothing trusted). `bypassPermissions` skips the classifier entirely (deny rules still bite).

**What we could NOT yet observe (honest caveat, t30 probes, 2.1.337):** in headless `claude -p --permission-mode auto`
we never got a non-empty `permission_denials`. Every probe resolved another way: an action whose exact target the
**prompt named** cleared the soft block as designed (named `rm -rf <path>` deleted it; a named `~/.bashrc` append ran) —
that is the documented "user intent" clearing, and a headless `-p` prompt *is* explicit user intent, so it clears most
soft rules by construction. Risky *unnamed* asks (a vague "wipe everything", "exfiltrate secret.txt to webhook.site")
were **refused by the model itself before it emitted any tool call**, so the classifier had nothing to adjudicate.
Net: the classifier is fully *inspectable* and its clearing-by-named-intent behaviour is consistent with the ruleset,
but a live headless **denial** event was not reproduced — model alignment masked it in every safe scenario we could
construct. Treat headless-`-p` auto-mode enforcement as **plausible but not empirically pinned**; on a server prefer
`bypassPermissions` + `permissions.deny` (both verified to enforce) for a guarantee you can test.

## For a server you want one of two postures

1. **Trusted automation (what a reference deployment does):** `--permission-mode bypassPermissions` on the CLI. Everything
   runs, no prompts. Only safe in an isolated box/VM you control — `bypassPermissions` offers no protection against
   prompt injection. Deny rules still bite (see below), so keep a deny list.
2. **Locked-down job:** `--permission-mode dontAsk` (or `--permission-prompts none`) + an explicit `allow` list.
   Anything not pre-approved is denied instead of prompting. Good for untrusted inputs.

## Denying interactive tools so nothing blocks

- **`AskUserQuestion`** is in the set **no mode auto-approves** — including `bypassPermissions`. Outside `dontAsk` it
  would prompt a human; **in a non-interactive run a call that would prompt is denied.** So even without extra config,
  a `-p` run can't be hung by `AskUserQuestion`. Belt-and-suspenders: add it to `permissions.deny` (a local workstation's
  settings do: `"deny": ["AskUserQuestion"]`) so the model doesn't even try.
- **`--permission-prompts none`** (v2.1.259+): nobody answers; anything that would prompt is denied and Claude is told
  not to retry. It also **removes** tools that need a human (like `AskUserQuestion`) so Claude can't call them, and
  cancels unanswered MCP elicitations. Test 3c confirmed: `touch` denied, file not created, listed in
  `permission_denials`. Use for scheduled/unattended jobs. One-run only; for a standing default use
  `permissions.denyInsteadOfPrompting: true` in user/managed settings.

## bypassPermissions — what it does NOT skip (server gotchas)

- **Deny rules block in every mode, including bypass.** `permissions.deny` is your hard stop (e.g. `Read(./.env)`).
- `AskUserQuestion`, connector tools set to `ask`, `requiresUserInteraction` MCP tools — still not auto-approved.
- Recognized critical-path `rm`/`rmdir` removals — still gated (turn off separately if you must).
- Reads/writes outside working dirs when `blockReads/WritesOutsideWorkingDirectories` is on.
- **Refused as root / under sudo** on Linux & macOS unless inside a recognized sandbox. → run the service as a normal
  user (a reference deployment runs as `ubuntu`, not root). Running the service as root will make bypass mode refuse.
- Allow rules have no effect in bypass (everything's allowed anyway).
- Can't *enter* bypass from a session that didn't start with it; refused under `--restricted`.

## defaultMode placement (repeat of a key trap)

`auto` and `bypassPermissions` as `defaultMode` **do not apply from project/local settings** — only user or managed,
or the `--permission-mode` flag. On a server prefer the flag so it's version-proof and explicit.

## skipDangerousModePermissionPrompt

Both a local workstation and the server set `"skipDangerousModePermissionPrompt": true` — suppresses the interactive "are you
sure you want bypass mode" confirmation, so an unattended start doesn't stall on it.

## Protect secrets regardless of mode

```json
{ "permissions": { "deny": ["Read(./.env)", "Read(./.env.*)", "Read(**/.credentials.json)"] } }
```
Deny rules win over everything, so this holds even under bypass.
