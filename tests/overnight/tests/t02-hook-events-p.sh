#!/usr/bin/env bash
# t02: which hook events actually FIRE under headless -p? Configure a command hook on each
# candidate event that appends its name to a fire-log, run a -p turn that uses a tool + submits
# a prompt + stops, then report which fired. Uses an isolated clone config so the live cfg is untouched.
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t02.log"; : > "$L"
HCFG="$CC_HOME/cfg-hooks"; FIRE="$CC_HOME/hook-fires.txt"
rm -rf "$HCFG"; cp -r "$CC_CFG" "$HCFG"; : > "$FIRE"

EVENTS="SessionStart UserPromptSubmit PreToolUse PostToolUse Notification Stop SubagentStop PreCompact SessionEnd"
python3 -I - "$HCFG/settings.json" "$FIRE" $EVENTS <<'PY'
import json,sys
cfg_path, fire = sys.argv[1], sys.argv[2]; events=sys.argv[3:]
try: cfg=json.load(open(cfg_path))
except: cfg={}
hooks=cfg.get("hooks",{})
for e in events:
    hooks[e]=[{"matcher":"*","hooks":[{"type":"command","command":f"echo {e} >> {fire}"}]}]
cfg["hooks"]=hooks
json.dump(cfg,open(cfg_path,"w"),indent=2)
PY

# a turn that forces a tool call (Bash) and then ends
CLAUDE_CONFIG_DIR="$HCFG" claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  -- "Use the Bash tool to run exactly: echo hi. Then reply with: DONE" >>"$L" 2>&1
sleep 2
FIRED="$(sort -u "$FIRE" 2>/dev/null | tr '\n' ' ')"
MISSING=""
for e in $EVENTS; do grep -qx "$e" "$FIRE" 2>/dev/null || MISSING="$MISSING $e"; done
emit t02-hook-events-p UNKNOWN "doc: 34 hook events exist; which fire under -p was [DOC]-only" \
  "under -p FIRED:[$FIRED] NOT-FIRED:[$MISSING ] (candidates: $EVENTS) ver=$CC_VERSION"
rm -rf "$HCFG"
