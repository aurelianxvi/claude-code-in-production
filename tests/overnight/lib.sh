#!/usr/bin/env bash
# Shared helpers for the overnight Claude Code fidelity battery.
# Runs INSIDE the test Lima VM (Ubuntu 24.04, systemd) as the service user.
# Every test sources this. No secrets are written to repo files: the token lives
# only in the VM's isolated settings (CC_CFG/settings.json env), never echoed.
set -uo pipefail

export CC_HOME="${CC_HOME:-$HOME/ccbattery}"      # isolated workspace root
export CC_CFG="${CC_CFG:-$CC_HOME/cfg}"           # CLAUDE_CONFIG_DIR (isolated, never a live seat)
export CLAUDE_CONFIG_DIR="$CC_CFG"
export PATH="$HOME/.local/bin:$PATH"
RESULTS_DIR="${RESULTS_DIR:-$CC_HOME/results}"
LOGDIR="${LOGDIR:-$CC_HOME/logs}"
mkdir -p "$RESULTS_DIR" "$LOGDIR"

CC_VERSION="$(claude --version 2>/dev/null | awk '{print $1}')"

# JSON string escaper (python, -I isolated)
jstr(){ python3 -I -c 'import json,sys;print(json.dumps(sys.stdin.read()))' ; }

# emit a one-line result record to the consolidated jsonl + per-test file.
# usage: emit <id> <verdict> <doc_claim> <observed_text>
# verdict: MATCH|MISMATCH|PASS|FAIL|UNKNOWN|SKIP|ERROR
emit(){
  local id="$1" verdict="$2" doc="$3"; shift 3; local obs="$*"
  local ts; ts="$(date -u +%FT%TZ)"
  python3 -I - "$id" "$verdict" "$doc" "$obs" "$ts" "$CC_VERSION" <<'PY' >> "$RESULTS_DIR/results.jsonl"
import json,sys
id,verdict,doc,obs,ts,ver=sys.argv[1:7]
print(json.dumps({"id":id,"verdict":verdict,"ts":ts,"cc_version":ver,"doc_claim":doc,"observed":obs[:4000]}))
PY
  echo "[$ts] $id -> $verdict ($CC_VERSION)"
}

# claude headless wrapper, LIMIT-AWARE. Captures stream-json so we can read usage + is_error.
# usage: cc_p <logfile> -- <extra claude args...> <<<"$PROMPT"   (prompt on stdin)
# Writes full stream to <logfile>. Returns: sets CC_IS_ERROR, CC_API_ERR, CC_RESULT, CC_USAGE.
# On a usage-limit / 429 it BACKS OFF (sleep) and signals the driver via a sentinel file.
cc_p(){
  local logf="$1"; shift
  [ "$1" = "--" ] && shift
  local prompt; prompt="$(cat)"
  : > "$logf"
  # stream-json requires --verbose; gate on is_error + api_error_status, NOT subtype
  claude -p --output-format stream-json --verbose --permission-mode bypassPermissions "$@" -- "$prompt" \
    >>"$logf" 2>>"$logf"
  local rc=$?
  CC_IS_ERROR="$(grep -o '"is_error":true' "$logf" | head -1)"
  CC_API_ERR="$(grep -oE '"api_error_status":[0-9]+' "$logf" | head -1 | grep -oE '[0-9]+')"
  CC_RESULT="$(python3 -I - "$logf" <<'PY'
import json,sys
res=""
for ln in open(sys.argv[1],encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="result": res=o.get("result","") or ""
print(res[:2000])
PY
)"
  CC_USAGE="$(grep -oE '"cache_read_input_tokens":[0-9]+|"input_tokens":[0-9]+|"cache_creation_input_tokens":[0-9]+' "$logf" | tr '\n' ' ')"
  # capture the rate_limit_event telemetry each run (utilization trace for the night; verified wire shape)
  python3 -I - "$logf" >> "$LOGDIR/util.log" 2>/dev/null <<'PY'
import json,sys,datetime
for ln in open(sys.argv[1],encoding='utf-8',errors='replace'):
    if '"rate_limit_event"' not in ln: continue
    try:o=json.loads(ln)
    except:continue
    info=o.get("rate_limit_info",{}); w=info.get("unifiedWindows") or {}
    f=w.get("five_hour",{}); d=w.get("seven_day",{})
    print(f"{datetime.datetime.utcnow().isoformat()}Z 5h={f.get('utilization')}({f.get('status')}) 7d={d.get('utilization')}({d.get('status')}) overage={info.get('overageStatus')}")
PY
  # limit-aware backoff: ONLY a real block — api 429, or a rate-limit window not 'allowed' / >=95% used
  local blocked
  blocked="$(python3 -I - "$logf" "${CC_API_ERR:-0}" <<'PY'
import json,sys
logf,api=sys.argv[1],sys.argv[2]
if api=="429": print("api429"); sys.exit()
bad=""
for ln in open(logf,encoding='utf-8',errors='replace'):
    if '"rate_limit_event"' not in ln: continue
    try:o=json.loads(ln)
    except:continue
    info=o.get("rate_limit_info",{})
    for wn,d in (info.get("unifiedWindows") or {}).items():
        if d.get("status") not in (None,"allowed") or (d.get("utilization") or 0)>=0.95:
            bad=f"{wn}:{d.get('status')}:{d.get('utilization')}"
    if info.get("status") not in (None,"allowed"): bad=bad or f"top:{info.get('status')}"
print(bad)
PY
)"
  if [ -n "$blocked" ]; then
    echo "$(date -u +%FT%TZ) LIMIT block=$blocked (api=$CC_API_ERR) — backing off" >> "$LOGDIR/limit.log"
    touch "$CC_HOME/.limit_backoff"
    return 42
  fi
  return $rc
}

# wait helper that logs long idle waits (so the watchdog knows we're alive, not hung)
nap(){ local s="$1" why="${2:-}"; echo "$(date -u +%FT%TZ) nap ${s}s $why" >> "$LOGDIR/heartbeat.log"; sleep "$s"; }
