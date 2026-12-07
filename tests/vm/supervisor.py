#!/usr/bin/env python3
"""Minimal headless-session supervisor for the systemd deploy test (mirrors reference-configs/supervisor-pattern.md).
Loops: claim inbox items -> one `claude -p --resume` turn -> persist session_id -> journal -> requeue on failure.
Exits cleanly on SIGINT/SIGTERM (so KillSignal=SIGINT stops it without a traceback / without losing the session)."""
import json, os, signal, subprocess, time
from pathlib import Path
BASE = Path(os.environ.get("CC_BASE", "/home/appuser/cc"))
INBOX = BASE / "inbox"; RUNNING = INBOX / ".running"; SIDP = BASE / "session_id"; JRN = BASE / "runs.jsonl"
MODEL = os.environ.get("CC_MODEL", "sonnet")
DROP = ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN")
stop = False
def onsig(s, f):
    global stop; stop = True
signal.signal(signal.SIGINT, onsig); signal.signal(signal.SIGTERM, onsig)
def take():
    RUNNING.mkdir(parents=True, exist_ok=True); claimed = []
    for p in sorted(INBOX.glob("*.json")):
        q = RUNNING / p.name
        try: p.replace(q); claimed.append(q)
        except FileNotFoundError: pass
    items = []
    for q in claimed:
        try: items.append(json.loads(q.read_text()))
        except Exception: items.append({"text": "(unreadable)"})
    return items, claimed
def putback(c):
    for q in c:
        try: q.replace(q.parent.parent / q.name)
        except Exception: pass
def done(c):
    for q in c: q.unlink(missing_ok=True)
def recover():
    if RUNNING.exists():
        for q in sorted(RUNNING.glob("*.json")):
            try: q.replace(q.parent.parent / q.name)
            except Exception: pass
def last_json(out):
    for l in reversed((out or "").strip().splitlines()):
        l = l.strip()
        if l.startswith("{"):
            try:
                d = json.loads(l)
                if "result" in d or "session_id" in d: return d
            except Exception: pass
    return {}
def run_turn(prompt, sid):
    cmd = ["claude", "-p", "--output-format", "json", "--permission-mode", "bypassPermissions",
           "--model", MODEL, "--strict-mcp-config", "--mcp-config", '{"mcpServers":{}}']
    if sid: cmd += ["--resume", sid]
    cmd += ["--", prompt]   # -- guards a prompt that may start with "-" (else claude parses it as a flag)
    env = {k: v for k, v in os.environ.items() if k not in DROP}
    p = subprocess.run(cmd, cwd=str(BASE), capture_output=True, text=True, stdin=subprocess.DEVNULL, env=env, timeout=300)
    return p.returncode, p.stdout, p.stderr
def main():
    BASE.mkdir(parents=True, exist_ok=True); INBOX.mkdir(exist_ok=True); recover()
    print(f"cc-supervisor: started pid={os.getpid()} model={MODEL}", flush=True)
    while not stop:
        items, claimed = take()
        if not items:
            time.sleep(2); continue
        sid = SIDP.read_text().strip() if SIDP.exists() else None
        prompt = "\n".join(f"- {it.get('text','')}" for it in items)
        t0 = time.time()
        try:
            rc, out, err = run_turn(prompt, sid)
        except FileNotFoundError as e:
            print(f"cc-supervisor: CLAUDE NOT FOUND ({e}); requeue (PATH trap?)", flush=True); putback(claimed); time.sleep(5); continue
        except Exception as e:
            print(f"cc-supervisor: run error {type(e).__name__}: {e}; requeue", flush=True); putback(claimed); time.sleep(5); continue
        res = last_json(out)
        if res.get("session_id"):
            tmp = SIDP.with_suffix(".tmp"); tmp.write_text(res["session_id"]); tmp.replace(SIDP)
        ok = rc == 0 and not res.get("is_error") and bool(res)
        rec = {"ts": round(time.time(), 1), "s": round(time.time() - t0, 1), "items": len(items), "ok": ok,
               "rc": rc, "sid": res.get("session_id"), "result": (res.get("result") or "")[:200]}
        with open(JRN, "a") as f: f.write(json.dumps(rec) + "\n")
        print("cc-supervisor: " + json.dumps(rec)[:300], flush=True)
        if ok: done(claimed)
        else:
            print(f"cc-supervisor: FAIL rc={rc} err_tail={ (err or '')[-300:]!r} out_tail={ (out or '')[-200:]!r}", flush=True)
            putback(claimed); time.sleep(5)
    print("cc-supervisor: stop signal -> clean exit", flush=True)
if __name__ == "__main__":
    try: main()
    except KeyboardInterrupt: print("cc-supervisor: KeyboardInterrupt -> clean exit", flush=True)
