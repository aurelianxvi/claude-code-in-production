#!/usr/bin/env bash
# t02b: register a command hook on ALL 35 known hook events (2.1.337 enum, extracted from binary)
# and record which actually FIRE on an ordinary headless -p turn (prompt + Bash tool + stop).
# Isolated clone config; live cfg untouched. Also captures stderr for "unknown event" rejections.
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t02b.log"; : > "$L"
HCFG="$CC_HOME/cfg-hooks2"; FIRE="$CC_HOME/hook-fires-full.txt"
rm -rf "$HCFG"; cp -r "$CC_CFG" "$HCFG"; : > "$FIRE"

EVENTS="PreToolUse PostToolUse PostToolUseFailure PostToolBatch Notification UserPromptSubmit UserPromptExpansion SessionStart SessionEnd Stop StopFailure Interrupt SubagentStart SubagentStop PreCompact PostCompact PreModelSwitch PostModelSwitch PermissionRequest PermissionDenied Setup TeammateIdle TaskCreated TaskCompleted Elicitation ElicitationResult ConfigChange WorktreeCreate WorktreeRemove InstructionsLoaded CwdChanged FileChanged DirectoryAdded MessageDisplay PreSkillShellCommand"

python3 -I - "$HCFG/settings.json" "$FIRE" $EVENTS <<"PY"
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

CLAUDE_CONFIG_DIR="$HCFG" claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  -- "Use the Bash tool to run exactly: echo hi. Then reply with: DONE" >>"$L" 2>&1
sleep 2
FIRED="$(sort -u "$FIRE" 2>/dev/null | tr "\n" " ")"
MISSING=""
for e in $EVENTS; do grep -qx "$e" "$FIRE" 2>/dev/null || MISSING="$MISSING $e"; done
# did the CLI complain about any event name in settings? (silent-drop vs reject)
WARN="$(grep -aiE "unknown|invalid|unrecognized" "$L" | grep -aiE "hook|event" | head -3 | tr "\n" "|")"
NFIRED=$(echo $FIRED | wc -w)
emit t02b-hook-events-full OK "35-event enum (binary-extracted, 2.1.337); which fire on ordinary -p turn" \
  "FIRED($NFIRED):[$FIRED] warn:[$WARN] NOT-FIRED:[$MISSING ] ver=$CC_VERSION"
echo "=== FIRED ($NFIRED) ==="; echo "$FIRED" | tr " " "\n" | grep -v "^$"
echo "=== settings-warnings ==="; echo "$WARN"
rm -rf "$HCFG"
