#!/usr/bin/env bash
# t34 — background sessions (--bg), attach/logs/stop lifecycle, --teleport refusal,
# remote-control token-scope refusal, and --environment id validation.
# All reproducible on the VM. The web env-create/archive flow is interactive (web only)
# and documented in knowledge/11 §3.0 / knowledge/14; not scripted here.
HERE="$(cd "$(dirname "$0")" && pwd)"; source "$HERE/../lib.sh"
WORK="$CC_HOME/t34ws"; rm -rf "$WORK"; mkdir -p "$WORK"; cd "$WORK"
CJ="$CC_CFG/.claude.json"

# --- a) --bg prereqs: trust the workspace + accept bypass (seed, as an interactive accept would) ---
python3 -I - "$CJ" "$WORK" <<'PY'
import json,sys
p,ws=sys.argv[1],sys.argv[2]
d=json.load(open(p))
d["bypassPermissionsModeAccepted"]=True
pr=d.setdefault("projects",{}).setdefault(ws,{})
pr["hasTrustDialogAccepted"]=True; pr["hasCompletedProjectOnboarding"]=True
json.dump(d,open(p,"w"))
PY

# --- b) start a background session ---
BG_OUT="$(timeout 40 claude --bg "echo T34MARKER && sleep 300" --permission-mode bypassPermissions 2>&1)"
ID="$(printf '%s' "$BG_OUT" | grep -oE 'backgrounded · [0-9a-f]+' | awk '{print $NF}')"
if [ -n "$ID" ]; then emit t34-bg MATCH "claude --bg starts a detached session and prints its id" "$BG_OUT"
else emit t34-bg FAIL "claude --bg starts a detached session" "$BG_OUT"; fi

# --- c) agents --json lists it WITHOUT a tty ---
sleep 2
AJ="$(claude agents --json 2>&1)"
if printf '%s' "$AJ" | grep -q "\"id\": \"$ID\"" 2>/dev/null || printf '%s' "$AJ" | grep -q "$ID"; then
  emit t34-agents MATCH "claude agents --json lists active sessions without a TTY" "$AJ"
else emit t34-agents FAIL "claude agents --json lists the bg session" "$AJ"; fi

# --- d) logs streams the live TUI buffer ---
LG="$(claude logs "$ID" 2>&1 | strings | tr -d '\0')"
if printf '%s' "$LG" | grep -q "T34MARKER"; then
  emit t34-logs MATCH "claude logs <id> streams the session's live TUI buffer" "contains T34MARKER command render"
else emit t34-logs UNKNOWN "claude logs <id> streams the live TUI buffer" "$(printf '%s' "$LG" | head -c 300)"; fi

# --- e) attach opens it in a terminal (needs a pty) ---
AT="$(timeout 10 script -q -c "claude attach $ID" /dev/null 2>&1 | strings | tr -d '\0')"
if printf '%s' "$AT" | grep -qi "Attaching" && printf '%s' "$AT" | grep -q "T34MARKER"; then
  emit t34-attach MATCH "claude attach <id> enters the alt-screen and renders the live session" "saw 'Attaching' + session render"
else emit t34-attach UNKNOWN "claude attach <id> opens the bg session in this terminal" "$(printf '%s' "$AT" | head -c 300)"; fi

# --- f) stop it ---
ST="$(claude stop "$ID" 2>&1)"
emit t34-stop "$(printf '%s' "$ST" | grep -qi "stopped" && echo MATCH || echo UNKNOWN)" \
  "claude stop <id> stops the background session" "$ST"

# --- g) --teleport is interactive-only (headless never starts a session) ---
# Two headless refusals seen depending on cwd/trust state, both meaning "not here":
#   • "...starts an interactive session. It stopped here because output isn't going to a terminal..."
#   • "No session ID provided for teleport"
TP="$(timeout 20 claude --teleport 2>&1)"
if printf '%s' "$TP" | grep -qiE "interactive session|isn't going to a terminal|No session ID provided for teleport"; then
  emit t34-teleport MATCH "--teleport is interactive-only; it never starts a session headlessly" "$TP"
else emit t34-teleport UNKNOWN "--teleport refuses headless" "$TP"; fi

# --- h) remote-control requires a FULL-SCOPE login token (inference-only token refused) ---
RC="$(timeout 20 script -q -c "claude remote-control --name t34rc" /dev/null 2>&1 | strings | tr -d '\0')"
if printf '%s' "$RC" | grep -qi "full-scope login token" || printf '%s' "$RC" | grep -qi "inference-only"; then
  emit t34-remotectl MATCH "remote-control needs a full-scope login token; inference-only token refused" \
    "$(printf '%s' "$RC" | grep -i token | head -1)"
else emit t34-remotectl UNKNOWN "remote-control token-scope refusal" "$(printf '%s' "$RC" | head -c 300)"; fi

# --- i) --environment accepts only ccpool_ ids; rejects an env_01 (anthropic cloud) id ---
EV="$(timeout 30 claude --environment env_01EXAMPLEEXAMPLEEXAMPLE -p "echo x" 2>&1)"
if printf '%s' "$EV" | grep -qi "expects a self-hosted environment id" && printf '%s' "$EV" | grep -q "ccpool_"; then
  emit t34-environment MATCH "--environment accepts only ccpool_ ids; rejects an env_01 cloud id" "$EV"
else emit t34-environment UNKNOWN "--environment id validation" "$EV"; fi

# cleanup any stray bg session
claude stop --any >/dev/null 2>&1 || true
