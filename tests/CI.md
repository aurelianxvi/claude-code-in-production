# Per-release re-verification (the "stay current" mechanism)

Keeping a reference accurate for a tool that ships several times a week is not a one-time audit — it's
re-running the matrix against every new release and catching the moment a behavior
changes. Three pieces implement that:

## 1. `tests/overnight/run-matrix.sh` — the deterministic pass
Runs the fast, self-contained, verdict-emitting tests (t00/t01/t02b/t02c/t08–t16;
**not** the long statistical TTL/idle ones) against whatever `claude` is installed,
appending one record per test to `results.jsonl`. Portable two ways:
- **VM / local:** source `overnight/lib.sh` (token already in the isolated `CC_CFG`).
- **CI:** export `CLAUDE_CODE_OAUTH_TOKEN`; the script bootstraps an isolated config.

```bash
bash tests/overnight/run-matrix.sh                         # full deterministic set
bash tests/overnight/run-matrix.sh --only "t08-mcp-init t15-sdk-deep"
```
Verified on 2.1.337: the wrapper dispatches, collects, runs the drift check, and
returns non-zero if any test crashed or drift was found.

## 2. `tests/version-delta.py` — the drift detector
For each test id, compares the **two most recent `cc_version`s** in `results.jsonl`.
A row whose `verdict` or `observed` text changed between versions is **CHANGED** — a
finding. Exit `3` if any row changed, else `0`.

```bash
python3 tests/version-delta.py                 # default results path
python3 tests/version-delta.py --json out.jsonl
```
Tested with a two-version fixture: catches both a verdict flip (PASS→FAIL) and an
observed-text-only change, leaves identical rows STABLE, exits 3 on drift.

## 3. `.github/workflows/verify-release.yml` — the trigger (inert until remote)
On a new release (via the `release-watcher` → `repository_dispatch:claude-release`,
a daily cron safety net, or manual `workflow_dispatch`): install that version, run
`run-matrix.sh`, upload `results.jsonl`, and **fail the job on any drift or test
crash** so a human re-confirms and updates `MATRIX.md` + the knowledge files.

This workflow does nothing until the repo has a GitHub remote and the
`CLAUDE_CODE_OAUTH_TOKEN` secret — it's the template, committed ahead of that.

## The loop
```
new release ─▶ run-matrix.sh (new cc_version rows) ─▶ version-delta.py
                                                          │
                              no drift ──▶ green, nothing to do
                              CHANGED  ──▶ red: re-run test, confirm, update docs
```
A CHANGED row is exactly the raw material of this project: a place where the tool
moved and the reference has to move with it.
