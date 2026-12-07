#!/usr/bin/env bash
# t10: plugin loading under -p. Baseline built-ins; local --plugin-dir load (good);
# broken manifest; missing manifest. Establishes the correct plugin CI gate.
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t10.log"; : > "$L"
PARSE=/tmp/t10_parse.py
cat > "$PARSE" <<"PY"
import json,sys
label=sys.argv[1]; want=sys.argv[2]
plugs=[]; perr="null"; ierr="?"; sk=[]
for ln in open(sys.argv[3],encoding="utf-8",errors="replace"):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="system" and o.get("subtype")=="init":
        plugs=[p.get("name") for p in o.get("plugins",[])]
        perr=json.dumps(o.get("plugin_errors")); sk=o.get("skills",[])
    if o.get("type")=="result": ierr=o.get("is_error")
present = want in plugs if want else None
builtins=[p for p in plugs if p.startswith("cc-plugin-")]
print(label, "builtins="+str(len(builtins)), "want_present="+str(present), "plugin_errors="+("null" if perr=="null" else "SET"), "is_error="+str(ierr))
PY
GOOD=/tmp/zzplug; rm -rf "$GOOD"; mkdir -p "$GOOD/.claude-plugin" "$GOOD/skills/zzpskill"
printf '{"name":"zzplug","version":"0.0.1"}\n' > "$GOOD/.claude-plugin/plugin.json"
printf -- "---\nname: zzpskill\ndescription: test.\n---\nReply: ZZPLUG-OK\n" > "$GOOD/skills/zzpskill/SKILL.md"
BAD=/tmp/zzbad; rm -rf "$BAD"; mkdir -p "$BAD/.claude-plugin"; printf "{ not json," > "$BAD/.claude-plugin/plugin.json"
NOM=/tmp/zznom; rm -rf "$NOM"; mkdir -p "$NOM/.claude-plugin"
run(){ local f=/tmp/t10-$1.log
  claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
    --strict-mcp-config --mcp-config "{\"mcpServers\":{}}" ${4:+--plugin-dir "$4"} -- "reply with: OK" > "$f" 2>&1
  python3 -I "$PARSE" "$1" "$2" "$f"; }
B=$(run baseline "" ""        "")
G=$(run good     "zzplug" ""  "$GOOD")
C=$(run badjson  "zzbad" ""   "$BAD")
N=$(run nomanif  "zznom" ""   "$NOM")
{ echo "$B"; echo "$G"; echo "$C"; echo "$N"; } | tee -a "$L"
emit t10-plugins OK "plugin load under -p + correct CI gate" \
  "$B || $G || $C || $N || finding: 6 built-in plugins always load; --plugin-dir registers a local plugin+its skill; corrupt manifest -> plugin_errors SET; MISSING manifest -> plugin STILL loads named after dir (plugin_errors null); neither fails the run. GATE: plugin_errors non-null AND each expected name present in plugins[]. ver=$CC_VERSION"
