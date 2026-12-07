#!/usr/bin/env bash
# t17 — exact effects of --safe-mode and --restricted (vs a normal run), 2.1.337.
source ~/overnight/lib.sh
# restricted ignores settings files (where our OAuth token lives) -> pass token via env
TOK="$(python3 -I -c 'import json;print(json.load(open(__import__("os").environ["CC_CFG"]+"/settings.json"))["env"]["CLAUDE_CODE_OAUTH_TOKEN"])')"
export CLAUDE_CODE_OAUTH_TOKEN="$TOK"
CFG=/tmp/cfg_t17; rm -rf "$CFG"; cp -a "$CC_CFG" "$CFG"

# grab the system/init event for a given set of extra flags; print a compact summary
initsum(){  # args: label ; extra flags...
  local label="$1"; shift
  local L="/tmp/t17_${label}.jsonl"
  CLAUDE_CONFIG_DIR=$CFG claude -p --output-format stream-json --verbose "$@" -- "say hi" > "$L" 2>"/tmp/t17_${label}.err"
  local rc=$?
  python3 -I - "$L" "$label" "$rc" <<'PY'
import json,sys
L,label,rc=sys.argv[1],sys.argv[2],sys.argv[3]
init=None; is_err=None; api=None
for ln in open(L,encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="system" and o.get("subtype")=="init": init=o
    if o.get("type")=="result": is_err=o.get("is_error"); api=o.get("api_error_status")
if not init:
    print(f"{label}: NO-INIT rc={rc} is_err={is_err} api={api}"); sys.exit()
def names(x):
    if isinstance(x,list): return x
    return x
tools=init.get("tools") or []
skills=init.get("skills") or []
plugins=[p.get("name") if isinstance(p,dict) else p for p in (init.get("plugins") or [])]
print(f"{label}: rc={rc} is_err={is_err} api={api}")
print(f"   permissionMode={init.get('permissionMode')}")
print(f"   tools({len(tools)})={sorted(tools)}")
print(f"   has_Bash={'Bash' in tools} has_WebFetch={'WebFetch' in tools}")
print(f"   skills({len(skills)})={sorted(skills)[:8]}{'...' if len(skills)>8 else ''}")
print(f"   plugins({len(plugins)})={sorted(plugins)}")
PY
}

echo "########## NORMAL ##########"; initsum normal
echo "########## --safe-mode ##########"; initsum safemode --safe-mode
echo "########## --restricted ##########"; initsum restricted --restricted
echo "########## --restricted --tools Bash,WebFetch ##########"; initsum restricted_tools --restricted --tools Bash --tools WebFetch
echo "########## --restricted --permission-mode bypassPermissions (expect refusal) ##########"
CLAUDE_CONFIG_DIR=$CFG claude -p --output-format json --restricted --permission-mode bypassPermissions -- "hi" >/tmp/t17_bp.json 2>/tmp/t17_bp.err; echo "exit=$?  stderr=$(head -c200 /tmp/t17_bp.err)"
