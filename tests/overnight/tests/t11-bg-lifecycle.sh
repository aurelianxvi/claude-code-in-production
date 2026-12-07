#!/usr/bin/env bash
# t11: background-agent lifecycle on a server. Gates + start/list/logs/rm.
# Isolated clone cfg; pre-seeds bypassPermissionsModeAccepted + workspace trust (M7).
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t11.log"; : > "$L"
HCFG="$CC_HOME/cfg-bg"; rm -rf "$HCFG"; cp -r "$CC_CFG" "$HCFG"
WORK=/tmp/bgwork; rm -rf "$WORK"; mkdir -p "$WORK"; rm -f /tmp/bg_marker.txt
# Gate 1: --bg + -p conflict
CONFLICT=$(CLAUDE_CONFIG_DIR="$HCFG" claude --bg -p -- "x" 2>&1 | grep -oiE "bg and --print conflict" | head -1)
# Gate 2: bypass disclaimer (before seeding)
DISC=$(cd "$WORK" && CLAUDE_CONFIG_DIR="$HCFG" claude --bg --permission-mode bypassPermissions -- "x" 2>&1 | grep -oiE "requires accepting the disclaimer" | head -1)
# seed both flags
python3 -I - "$HCFG/.claude.json" "$WORK" <<"PY"
import json,sys
p,work=sys.argv[1],sys.argv[2]; d=json.load(open(p))
d["bypassPermissionsModeAccepted"]=True
d.setdefault("projects",{}).setdefault(work,{})["hasTrustDialogAccepted"]=True
json.dump(d,open(p,"w"))
PY
cd "$WORK"
START=$(CLAUDE_CONFIG_DIR="$HCFG" claude --bg --permission-mode bypassPermissions --strict-mcp-config --mcp-config "{\"mcpServers\":{}}" -- "Use the Bash tool to run: echo BG_RAN > /tmp/bg_marker.txt. Then say DONE." 2>&1)
BGID=$(echo "$START" | grep -oE "backgrounded · [0-9a-f]+" | awk "{print \$3}")
# poll until done
for i in $(seq 1 20); do
  ST=$(CLAUDE_CONFIG_DIR="$HCFG" claude agents --json --all 2>/dev/null | python3 -I -c "import json,sys;a=json.load(sys.stdin);print(a[0].get(\"state\") if a else \"none\")" 2>/dev/null)
  [ "$ST" = "done" ] && break; sleep 2
done
MARK=$(cat /tmp/bg_marker.txt 2>/dev/null)
LOGLEN=$(CLAUDE_CONFIG_DIR="$HCFG" claude logs "$BGID" 2>/dev/null | wc -c)
CLAUDE_CONFIG_DIR="$HCFG" claude rm "$BGID" >/dev/null 2>&1
AFTER=$(CLAUDE_CONFIG_DIR="$HCFG" claude agents --json --all 2>/dev/null | python3 -I -c "import json,sys;print(len(json.load(sys.stdin)))" 2>/dev/null)
R="conflict=[$CONFLICT] disclaimer=[$DISC] started=[$BGID] final_state=[$ST] marker=[$MARK] logbytes=[$LOGLEN] count_after_rm=[$AFTER]"
echo "$R" | tee -a "$L"
emit t11-bg-lifecycle OK "background-agent lifecycle + gates under -p/server" \
  "$R || finding: --bg conflicts with -p (positional prompt only); bypass needs bypassPermissionsModeAccepted=true + M7 workspace trust pre-seeded; start->auto-named->agents --json{id,name,status,state}->logs(ANSI terminal replay)->rm. A bg session IS a real interactive session. ver=$CC_VERSION"
rm -rf "$HCFG"
