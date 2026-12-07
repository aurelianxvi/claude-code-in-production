#!/usr/bin/env bash
# t07 (FIXED): token-rotation fidelity for the token pool. Two DIFFERENT accounts (seat-02@example-org,
# owner@example-org) => independent 5-hour quotas. ONE persistent config dir holds the session; between turns
# ONLY the token in settings.json is rewritten (that's what "rotation" is). Proves:
#   A) a fresh `-p --resume` process reads the token anew each turn (swapped token picked up; bad token fails);
#   B) a detect->rotate->continue wrapper recovers from a blocked token WITHOUT burning quota (BAD = sim block);
#   C) whether the resumed conversation's prompt cache survives a swap to a DIFFERENT account.
source "$(dirname "$0")/../lib.sh"
POOL="$CC_HOME/pool.env"
TOKA="$(awk '/seat-02@example-org/{print $2}' "$POOL")"
TOKB="$(awk '/owner@example-org/{print $2}' "$POOL")"
BAD="sk-ant-oat01-INVALIDINVALIDINVALIDINVALIDINVALIDINVALIDINVALIDINVALIDINVALID-badtok00AA"
C="$CC_HOME/cfg-rot"; rm -rf "$C"; mkdir -p "$C"
printf '{ "projects": { "%s": { "hasTrustDialogAccepted": true } } }' "$CC_HOME" > "$C/.claude.json"
set_tok(){ printf '{ "env": { "CLAUDE_CODE_OAUTH_TOKEN": "%s" }, "permissions": { "defaultMode": "bypassPermissions" } }' "$1" > "$C/settings.json"; }

turn(){ # $1=token $2=idflag(e.g. "--session-id X" or "--resume X") $3=prompt $4=tag  => "ok|fail cr=N res='...'"
  set_tok "$1"
  local out; out="$(CLAUDE_CONFIG_DIR="$C" claude -p --output-format json --permission-mode bypassPermissions \
       $2 --model sonnet -- "$3" </dev/null 2>"$LOGDIR/t07-$4.err")"
  echo "$out" > "$LOGDIR/t07-$4.json"
  python3 -I - "$LOGDIR/t07-$4.json" "$LOGDIR/t07-$4.err" <<'PY'
import json,sys
try: o=json.load(open(sys.argv[1]))
except Exception:
    err=open(sys.argv[2]).read()[:80] if __import__('os').path.exists(sys.argv[2]) else ""
    raw=open(sys.argv[1]).read()[:80]
    print(f"fail(nonjson) cr=0 res='{(err or raw).strip()[:50]}'"); sys.exit()
ie=o.get("is_error"); cr=o.get("usage",{}).get("cache_read_input_tokens",0); res=(o.get("result") or "")[:40]
print(f"{'ok' if ie is False else 'fail('+str(ie)+')'} cr={cr} res='{res}'")
PY
}

SID="$(python3 -I -c 'import uuid;print(uuid.uuid4())')"
# PART A — fresh-process pickup (session persists in $C; only token changes)
A1="$(turn "$TOKA" "--session-id $SID" "Remember the word ROTOR9. Reply: SEEDED" seed)"
Abad="$(turn "$BAD"  "--resume $SID"    "Reply: X" bad)"                                   # expect FAIL
Aswap="$(turn "$TOKB" "--resume $SID"   "What word did you store? Reply only the word." swap)"  # expect OK + ROTOR9
# PART C — cache across account swap (back-to-back, within TTL)
Cwarm="$(turn "$TOKA" "--resume $SID" "Reply: WARMCHK" cwarm)"
Cswap="$(turn "$TOKB" "--resume $SID" "Reply: SWAPCHK" cswap)"
# PART B — detect->rotate->continue (BAD first = simulated block, no quota burn)
SID2="$(python3 -I -c 'import uuid;print(uuid.uuid4())')"
turn "$TOKA" "--session-id $SID2" "Reply: SEED2" seed2 >/dev/null
rotate(){ local tried=""; for tok in "$BAD" "$TOKB"; do
    local r; r="$(turn "$tok" "--resume $SID2" "Reply: ROTATEDOK" rot${RANDOM})"; tried="$tried[${r%% *}]"
    [ "${r%% *}" = ok ] && { echo "ROTATED-OK after:$tried"; return; }; done; echo "ALL-FAILED:$tried"; }
B="$(rotate)"

emit t07-token-rotation UNKNOWN "token pool: fresh-process token pickup, detect->rotate->continue, cache-across-swap" \
  "A(pickup): seed=[$A1] bad=[$Abad] swapB=[$Aswap] | C(cache-across-account-swap): warmA=[$Cwarm] swapB=[$Cswap] | B(rotate-logic): $B | interpret: bad=FAIL & swapB=OK+ROTOR9 => each -p reads token fresh + session survives swap; swapB cr~0 while warmA cr high => prompt cache is per-ACCOUNT (lost on cross-account rotation). ver=$CC_VERSION"
rm -rf "$C"
