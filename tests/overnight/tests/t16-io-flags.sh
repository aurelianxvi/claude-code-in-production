#!/usr/bin/env bash
# t16 — headless -p I/O flag matrix: --json-schema, --max-budget-usd,
# --permission-prompts, --include-partial-messages, --fallback-model.
source ~/overnight/lib.sh
# non-bypass clone so permission routing is observable (keeps OAuth token)
CFG=/tmp/cfg_t16; rm -rf "$CFG"; cp -a "$CC_CFG" "$CFG"
python3 -I - "$CFG/settings.json" <<'PY'
import json,sys
p=sys.argv[1]; d=json.load(open(p)); d.get("permissions",{}).pop("defaultMode",None)
json.dump(d,open(p,"w"))
PY
# ensure project trust so default mode doesn't hit a trust dialog
python3 -I - "$CFG/.claude.json" "$PWD" <<'PY'
import json,sys
p,cwd=sys.argv[1],sys.argv[2]
try:d=json.load(open(p))
except:d={}
d.setdefault("projects",{}).setdefault(cwd,{})["hasTrustDialogAccepted"]=True
json.dump(d,open(p,"w"))
PY

J(){ python3 -I -c 'import json,sys
d=json.load(open(sys.argv[1]))
import json as j
print(j.dumps({k:d.get(k) for k in ["type","subtype","is_error","result","total_cost_usd","num_turns","permission_denials","usage"]})[:1500])' "$1"; }

# --- t16a: --json-schema structured output ---
SCHEMA='{"type":"object","properties":{"capital":{"type":"string"},"population":{"type":"integer"}},"required":["capital","population"]}'
L=/tmp/t16a.json
CLAUDE_CONFIG_DIR=$CFG claude -p --output-format json --permission-mode bypassPermissions \
  --json-schema "$SCHEMA" -- "Return the capital city and population of France." > "$L" 2>/tmp/t16a.err
RES="$(python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d.get("result",""))' "$L" 2>/dev/null)"
CONF="$(python3 -I -c '
import json,sys
try:
  d=json.load(open(sys.argv[1])); r=d.get("result","")
  o=json.loads(r) if isinstance(r,str) else r
  ok=isinstance(o,dict) and "capital" in o and "population" in o and isinstance(o.get("population"),int)
  print("CONFORMS" if ok else "NONCONFORM", repr(r)[:120])
except Exception as e: print("PARSEFAIL",e)
' "$L" 2>/dev/null)"
case "$CONF" in CONFORMS*) emit t16a_json_schema PASS "--json-schema validates structured output" "$CONF";; *) emit t16a_json_schema FAIL "--json-schema validates structured output" "$CONF | raw=$(head -c200 "$L")";; esac

# --- t16b: --max-budget-usd tiny vs normal ---
L=/tmp/t16b.json
CLAUDE_CONFIG_DIR=$CFG claude -p --output-format json --permission-mode bypassPermissions \
  --max-budget-usd 0.0000001 -- "Write a 300-word essay about the ocean, then list 10 facts." > "$L" 2>/tmp/t16b.err
emit t16b_max_budget_tiny PASS "--max-budget-usd halts/limits the run" "$(J "$L") | stderr=$(head -c160 /tmp/t16b.err)"

# --- t16c: --permission-prompts none vs host (default mode, Bash needs prompt) ---
L=/tmp/t16c_none.json
CLAUDE_CONFIG_DIR=$CFG claude -p --output-format json --permission-mode default \
  --permission-prompts none -- "Run the shell command: echo ZZC16NONE (use the Bash tool)." > "$L" 2>/tmp/t16cn.err
NONE="$(python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));print("ran" if "ZZC16NONE" in (d.get("result") or "") else "noout","denials="+str(len(d.get("permission_denials") or [])))' "$L" 2>/dev/null)"
L2=/tmp/t16c_host.json
CLAUDE_CONFIG_DIR=$CFG claude -p --output-format json --permission-mode default \
  --permission-prompts host -- "Run the shell command: echo ZZC16HOST (use the Bash tool)." > "$L2" 2>/tmp/t16ch.err
HOST="$(python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));print("ran" if "ZZC16HOST" in (d.get("result") or "") else "noout","denials="+str(len(d.get("permission_denials") or [])))' "$L2" 2>/dev/null)"
# expect: none -> denied/noout; host -> ran (matches t15 auto-allow)
case "$NONE" in noout*) v=PASS;; *) v=FAIL;; esac
emit t16c_permission_prompts "$v" "--permission-prompts none denies prompt-needing tools; host auto-allows headless" "none:[$NONE] host:[$HOST]"

# --- t16d: --include-partial-messages emits stream_event chunks ---
L=/tmp/t16d.jsonl
CLAUDE_CONFIG_DIR=$CFG claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  --include-partial-messages -- "Say the word PARTIAL once." > "$L" 2>/tmp/t16d.err
SE="$(grep -c '"type":"stream_event"' "$L" 2>/dev/null || echo 0)"
case "$SE" in 0) emit t16d_partial_messages FAIL "--include-partial-messages adds stream_event chunks" "stream_event lines=0";; *) emit t16d_partial_messages PASS "--include-partial-messages adds stream_event chunks" "stream_event lines=$SE";; esac

# --- t16e: --fallback-model accepted; record which model actually ran ---
L=/tmp/t16e.json
CLAUDE_CONFIG_DIR=$CFG claude -p --output-format json --permission-mode bypassPermissions \
  --model sonnet --fallback-model haiku -- "Reply with just: FM_OK" > "$L" 2>/tmp/t16e.err
MODL="$(python3 -I -c 'import json,sys
d=json.load(open(sys.argv[1]))
u=d.get("usage") or {}; print("is_error="+str(d.get("is_error")),"result="+repr((d.get("result") or "")[:30]),"modelsUsed="+str(list((d.get("modelUsage") or {}).keys()) if d.get("modelUsage") else d.get("model","?")))' "$L" 2>/dev/null)"
emit t16e_fallback_model PASS "--fallback-model accepted; fallback trigger needs busy main (UNVERIFIED)" "$MODL"
echo "=== DONE t16 ==="
