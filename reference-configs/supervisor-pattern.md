# Headless resumed-session supervisor — the pattern

This is an **illustrative Linux/headless supervisor**, not a drop-in production service.
The queue-to-prompt adapter `build_prompt()` is application-specific and intentionally omitted.
The structured-output and credential-selection helpers in [rate_limit.py](rate_limit.py) have
credential-free regression tests. Historical CLI/systemd observations remain versioned in
[the matrix](../tests/MATRIX.md); an offline test does not re-verify a new CLI release.

For the separate, field-tested **macOS interactive tmux + Telegram supervisor**, see
[local-rotation/](local-rotation/). Its quota trigger, process shutdown, and recovery policy
are different. Do not transplant interactive signals or screen handling into this `-p` loop.

## Credential and session requirements

- `seat-pool.json` is a nonempty JSON array of **absolute config-directory paths**, not raw tokens.
  Each directory contains private `settings.json` with its own `env.CLAUDE_CODE_OAUTH_TOKEN`.
- Use accounts from the intended org/tier. Multiple tokens for one account share its quota.
- All seats must expose the **same `projects/` history directory** so `--resume` can find the
  existing conversation after a swap. Share transcript storage, not credentials or `.claude.json`.
  The local bundle's overlay builder is one example of this separation.
- Every attempt starts a **fresh process** with the selected `CLAUDE_CONFIG_DIR` and explicit
  `--settings`. Changing a shell variable or settings file is not a promised hot swap for a
  running interactive process. No other session's active settings file is rewritten.
- This example deliberately loads user/CLI settings only (`--setting-sources user`). Add project
  settings only after auditing their credential overrides. Managed org policy still applies.

```python
#!/usr/bin/env python3
import fcntl, json, os, signal, subprocess, time
from pathlib import Path
from rate_limit import parse_output, ready_index, validate_pool

SESSION = os.environ["SESSION_NAME"]
CFG = Path.home() / SESSION
INBOX = Path("/var/lib/ccref/session-inbox") / SESSION
RUN_MAX_S = 2 * 3600
POOL = validate_pool(json.loads((CFG / "seat-pool.json").read_text()))

# CLI settings pin OAuth; remove inherited competing auth sources too.
DROP_ENV = ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN",
            "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY")
ADD_ENV = {"BASH_DEFAULT_TIMEOUT_MS": "600000", "BASH_MAX_TIMEOUT_MS": "1800000",
           "CLAUDE_CODE_RESUME_INTERRUPTED_TURN": "1", "CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS": "60000",
           "CLAUDE_CODE_DISABLE_BACKGROUND_TASKS": "1"}

def take_all():
    running = INBOX / ".running"
    running.mkdir(parents=True, exist_ok=True)
    claimed = []
    for path in sorted(INBOX.glob("*.json")):
        target = running / path.name
        try:
            path.replace(target)
            claimed.append(target)
        except FileNotFoundError:
            pass
    return [json.loads(path.read_text()) for path in claimed], claimed

def put_back(claimed):
    for path in claimed:
        path.replace(path.parent.parent / path.name)

def done(claimed):
    for path in claimed:
        path.unlink(missing_ok=True)

def run_claude(prompt, sid, profile):
    model = (CFG / "model").read_text().strip() if (CFG / "model").exists() else "opus"
    cmd = ["claude", "-p", "--output-format", "stream-json", "--verbose",
           "--setting-sources", "user", "--settings", str(profile / "settings.json"),
           "--permission-mode", "bypassPermissions", "--model", model,
           "--strict-mcp-config", "--mcp-config", '{"mcpServers":{}}']
    if sid:
        cmd += ["--resume", sid]
    cmd += ["--", prompt]
    env = {k: v for k, v in os.environ.items() if k not in DROP_ENV}
    env.update(ADD_ENV)
    env["CLAUDE_CONFIG_DIR"] = str(profile)
    process = subprocess.Popen(cmd, cwd=CFG, stdout=subprocess.PIPE, text=True,
                               start_new_session=True, env=env, stdin=subprocess.DEVNULL)
    try:
        output, _ = process.communicate(timeout=RUN_MAX_S)
    except subprocess.TimeoutExpired:
        for sig, wait in ((signal.SIGINT, 60), (signal.SIGTERM, 30), (signal.SIGKILL, 10)):
            try:
                os.killpg(process.pid, sig)
                process.wait(wait)
                break
            except (ProcessLookupError, subprocess.TimeoutExpired):
                continue
        output = ""
    try:
        os.killpg(process.pid, signal.SIGKILL)  # reap remaining children before the next writer
    except ProcessLookupError:
        pass
    return process.returncode, output

def main():
    INBOX.mkdir(parents=True, exist_ok=True)
    lock = open(INBOX / ".lock", "w")
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    for path in sorted((INBOX / ".running").glob("*.json")):
        path.replace(path.parent.parent / path.name)
    sid_path = CFG / "session_id"
    index, cooldowns = 0, {}
    while True:
        items, claimed = take_all()
        if not items:
            time.sleep(3)
            continue
        sid = sid_path.read_text().strip() if sid_path.exists() else None
        prompt = build_prompt(items)  # application adapter; preserve item IDs and per-run rules
        rc, output = run_claude(prompt, sid, POOL[index])
        result, limited, reset_at = parse_output(output)
        if result.get("session_id"):
            temporary = sid_path.with_suffix(".tmp")
            temporary.write_text(result["session_id"])
            temporary.replace(sid_path)
        ok = rc == 0 and bool(result) and not result.get("is_error") and not result.get("api_error_status")
        if ok:
            done(claimed)
            # ... deliver result via an application-specific, idempotent outbox ...
            continue
        put_back(claimed)  # exactly once in this failure branch
        now = time.time()
        if limited:
            cooldowns[index] = max(now + 120, (reset_at + 120) if reset_at else now + 120)
            candidate = ready_index(POOL, index, cooldowns, now)
            if candidate is not None:
                index = candidate  # next attempt reads this profile's settings, not just a shell token
                continue
            time.sleep(max(1, min(cooldowns.values()) - now))
            candidate = ready_index(POOL, index, cooldowns, time.time())
            if candidate is not None:
                index = candidate
        else:
            # Auth, network, permission, invalid model and generic 429 are not quota rotation.
            # A production adapter should surface/quarantine them with bounded retries.
            time.sleep(120)

if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
```

## Wait instead of rotate

For a one-seat pool, the same code waits until the structured reset epoch plus its buffer.
When both windows are rejected, it waits for the later reset. Missing epochs use a bounded
backoff; no timezone/prose guess is made. A generic HTTP 429 is not sufficient evidence of
subscription quota exhaustion.

The helpers consume **stream-json** events and the final result. An `allowed` rate event is
not exhaustion, and `subtype: success` alone is not success. The old UTC-only regex is retained
only as a negative regression fixture in tests, not in the recommended supervisor.

## Scope of the guarantees

This queue example is **at least once**, not exactly once: a crash after an external effect
but before `done()` can replay an item. Reconcile uncertain outcomes with stable operation IDs;
never blindly replay orders, payments, team posts, or other external writes. Queue recovery and
rotation do not make those actions idempotent. Permission mode in the sketch follows the
historical unattended reference; configure permissions and tool access for your deployment.

Keep credentials and snapshots out of the repository and any web-served directory. Use private
files (0600), a single writer per conversation, healthy-account selection, retry limits, and
operator-visible status. The local interactive bundle implements additional guards and a
Telegram input journal; those are not implicit features of this headless sketch.
