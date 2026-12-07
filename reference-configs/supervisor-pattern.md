# Headless resumed-session supervisor — the pattern

A minimal, copy-pasteable version of a production supervisor. It is a pseudocode/Python sketch — a real one
typically adds more (chat posting, hot-reload, browser-MCP gating). Everything here is a behavior verified by
test. See knowledge/05 and 04.

```python
#!/usr/bin/env python3
import json, os, signal, subprocess, time, uuid, fcntl, re
from pathlib import Path

SESSION = os.environ["SESSION_NAME"]          # from the systemd %i
CFG     = Path.home() / SESSION                  # per-session dir: holds session_id + model
INBOX   = Path("/var/lib/ccref/session-inbox") / SESSION
RUN_MAX_S = 2 * 3600

# Scrub creds that would outrank the OAuth token in -p (VERIFIED: a present API key 401s the run).
DROP_ENV = ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN")
# Unattended knobs: long bash, continue interrupted turn on resume, bound background wait, no background tasks.
ADD_ENV  = {"BASH_DEFAULT_TIMEOUT_MS": "600000", "BASH_MAX_TIMEOUT_MS": "1800000",
            "CLAUDE_CODE_RESUME_INTERRUPTED_TURN": "1", "CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS": "60000",
            "CLAUDE_CODE_DISABLE_BACKGROUND_TASKS": "1"}

LIMIT_RE = re.compile(r"hit your [^\n]*limit[^\n]*?resets\s+(\d{1,2})(?::(\d{2}))?\s*([ap]m)\s*\(UTC\)", re.I)

def limit_reset(text, now=None):                 # epoch of the named reset, or None
    import datetime
    m = LIMIT_RE.search(text or "")
    if not m: return None
    h = int(m.group(1)) % 12 + (12 if m.group(3).lower() == "pm" else 0)
    now = now or time.time()
    t = datetime.datetime.fromtimestamp(now, datetime.timezone.utc).replace(
        hour=h, minute=int(m.group(2) or 0), second=0, microsecond=0)
    if t.timestamp() <= now - 60: t += datetime.timedelta(days=1)
    return t.timestamp()

def take_all():                                  # claim every queued item atomically (crash-safe)
    run = INBOX / ".running"; run.mkdir(parents=True, exist_ok=True)
    claimed = []
    for p in sorted(INBOX.glob("*.json")):
        q = run / p.name
        try: p.replace(q); claimed.append(q)
        except FileNotFoundError: pass
    return [json.loads(q.read_text()) for q in claimed], claimed

def put_back(claimed):                            # never drop work on failure
    for q in claimed: q.replace(q.parent.parent / q.name)
def done(claimed):
    for q in claimed: q.unlink(missing_ok=True)

def run_claude(prompt, sid):
    model = (CFG / "model").read_text().strip() if (CFG / "model").exists() else "claude-opus-5-5"
    cmd = ["claude", "-p", "--output-format", "json",
           "--permission-mode", "bypassPermissions", "--model", model,
           "--strict-mcp-config", "--mcp-config", '{"mcpServers":{}}']   # start with ZERO MCP servers
    if sid: cmd += ["--resume", sid]
    cmd += ["--", prompt]   # VERIFIED on a real systemd deploy (2.1.336): a prompt that begins with "-" (e.g. a
                            # bullet list "- item") is parsed as an unknown CLI option -> run exits 1, no result.
                            # The "--" separator forces the prompt to be positional. Always pass the prompt last.
    env = {k: v for k, v in os.environ.items() if k not in DROP_ENV}; env.update(ADD_ENV)
    p = subprocess.Popen(cmd, cwd=CFG, stdout=subprocess.PIPE, text=True,
                         start_new_session=True, env=env, stdin=subprocess.DEVNULL)   # </dev/null !
    try:
        out, _ = p.communicate(timeout=RUN_MAX_S)
    except subprocess.TimeoutExpired:
        for sig, w in ((signal.SIGINT, 60), (signal.SIGTERM, 30), (signal.SIGKILL, 10)):
            try: os.killpg(p.pid, sig); p.wait(w); break
            except Exception: continue
        out = ""
    try: os.killpg(p.pid, signal.SIGKILL)          # reap leftover MCP/child processes
    except Exception: pass
    return p.returncode, out

def last_json(out):
    for line in reversed((out or "").strip().splitlines()):
        line = line.strip()
        if line.startswith("{"):
            try:
                d = json.loads(line)
                if "result" in d or "session_id" in d: return d
            except ValueError: pass
    return {}

def main():
    INBOX.mkdir(parents=True, exist_ok=True)
    lock = open(INBOX / ".lock", "w")
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)   # ONE worker per session; 2nd exits (no claude-side lock)
    # recover: anything left in .running from a crash goes back to the queue
    for q in sorted((INBOX / ".running").glob("*.json")) if (INBOX / ".running").exists() else []:
        q.replace(q.parent.parent / q.name)
    sid_p = CFG / "session_id"
    while True:
        items, claimed = take_all()
        if not items: time.sleep(3); continue
        sid = sid_p.read_text().strip() if sid_p.exists() else None
        prompt = build_prompt(items)                   # put per-run RULES in the prompt every turn (resumed
                                                        # system prompt is frozen until compaction)
        rc, out = run_claude(prompt, sid)
        res  = last_json(out)
        text = str(res.get("result") or "")
        if res.get("session_id"):                      # persist the resumable id (atomic)
            tmp = sid_p.with_suffix(".tmp"); tmp.write_text(res["session_id"]); tmp.replace(sid_p)
        ok = rc == 0 and not res.get("is_error") and bool(res)
        if not ok:
            put_back(claimed)
            reset = limit_reset(text) or limit_reset(out[-2000:])
            time.sleep(max((reset + 120 - time.time()) if reset else 120, 60))
            continue
        done(claimed)
        # ... post text wherever it belongs ...

if __name__ == "__main__":
    try: main()
    except KeyboardInterrupt: pass   # systemctl stop/restart sends SIGINT -> clean exit, not a crash
```

## Token rotation variant (when you'd rather not wait for the reset)

Replace the `not ok` branch's sleep with a rotation step when a pool of accounts is available:

```python
TOKENS = Path("/etc/ccref/token-pool").read_text().split()   # one OAuth token per line; or a list of CLAUDE_CONFIG_DIRs
idx = 0
...
if not ok and limit_reset(text):
    put_back(claimed)
    idx = (idx + 1) % len(TOKENS)
    os.environ["CLAUDE_CODE_OAUTH_TOKEN"] = TOKENS[idx]    # next account; weekly limits are per-account
    continue                                               # retry immediately on the fresh token
```

Keep the pool file mode 0600 and out of any web-served directory (a leaked `.env` via a public docroot is a classic incident). Redact tokens from logs.
