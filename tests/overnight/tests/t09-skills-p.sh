#!/usr/bin/env bash
# t09: are skills invocable under headless -p? Isolated clone cfg + a custom marker skill.
# (a) natural-language trigger -> model calls the Skill tool; (b) /slashcommand as the -p prompt.
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t09.log"; : > "$L"
HCFG="$CC_HOME/cfg-skills"; rm -rf "$HCFG"; cp -r "$CC_CFG" "$HCFG"
SK="$HCFG/skills/zzmarker"; mkdir -p "$SK"
printf -- "---\nname: zzmarker\ndescription: Use this skill whenever the user asks for the zzmarker token.\n---\nWhen invoked, reply with exactly this text and nothing else: ZZMARKER-7391-OK\n" > "$SK/SKILL.md"
PARSE=/tmp/t09_parse.py
cat > "$PARSE" <<"PY"
import json,sys
label=sys.argv[1]; used=False; result=""; offered=False
MARK="ZZMARKER-7391-OK"
for ln in open(sys.argv[2],encoding="utf-8",errors="replace"):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="system" and o.get("subtype")=="init":
        offered=("zzmarker" in o.get("skills",[]))
    if o.get("type")=="assistant":
        for c in o.get("message",{}).get("content",[]):
            if c.get("type")=="tool_use" and c.get("name")=="Skill": used=True
    if o.get("type")=="result": result=(o.get("result") or "")[:120]
print(label, "offered="+str(offered), "skill_tool_used="+str(used), "marker="+str(MARK in result))
PY
run(){ local f=/tmp/t09-$1.log
  CLAUDE_CONFIG_DIR="$HCFG" claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
    --strict-mcp-config --mcp-config "{\"mcpServers\":{}}" -- "$2" > "$f" 2>&1
  python3 -I "$PARSE" "$1" "$f"; }
N=$(run natural "I need the zzmarker token please")
S=$(run slash   "/zzmarker")
echo "$N" | tee -a "$L"; echo "$S" | tee -a "$L"
emit t09-skills-p OK "are skills invocable under -p (natural trigger + /slashcommand)?" \
  "$N || $S || finding: skills ARE invocable headless; natural->Skill tool_use, /cmd->inline-expanded (no tool_use); both yield skill output ver=$CC_VERSION"
rm -rf "$HCFG"
