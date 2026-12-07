# Changes by version — drift the detector has caught

Each entry is a behavior that **changed between two Claude Code releases**, caught by running the matrix against
both versions and diffing with `tests/version-delta.py`. This is the running record that makes "we stay current"
concrete: a dated list of what moved and when we caught it.

Format: one entry per changed behavior — the versions compared, the test that caught it, and the delta.

---

## 2.1.300 → 2.1.337

### `InstructionsLoaded` stopped firing on an ordinary `-p` turn  (test: t02b-hook-events-full)
- **2.1.300:** a baseline headless turn (prompt + one Bash call + stop, `bypassPermissions`) fired **9** hook
  events — the current 8 **plus `InstructionsLoaded`**.
- **2.1.337:** the same turn fires **8**; `InstructionsLoaded` **no longer fires** on a normal turn.
- **Impact:** a hook wired to `InstructionsLoaded` to run once per turn (e.g. to re-assert project rules) worked on
  2.1.300 and silently went quiet by 2.1.337. No error, no warning — just stops firing.
- **How caught:** installed 2.1.300 side-by-side on the VM, ran `run-matrix.sh --only t02b-hook-events-full` under
  each, `version-delta.py` flagged the row CHANGED.
- **Verified:** 2026-12-06, both versions on a disposable Lima VM (aarch64).

> Note: the detector initially also flagged `t08-mcp-init` CHANGED — a **false positive** from a `ver=<x>` stamp
> embedded in that test's observed text. `version-delta.py` now normalizes version literals before comparing, so
> only genuine behavior deltas surface. (MCP init behavior is identical across 2.1.300↔2.1.337.)
