#!/usr/bin/env bash
# t02c: do the CONDITIONAL hook events fire under -p when their trigger occurs?
# One isolated config with all 35 hooks registered; run several turns each engineered to
# hit a specific trigger, clearing the fire-log between turns to attribute fires per trigger.
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t02c.log"; : > "$L"
HCFG="$CC_HOME/cfg-htrig"; FIRE="$CC_HOME/htrig-fires.txt"
rm -rf "$HCFG"; cp -r "$CC_CFG" "$HCFG"
# a skill that runs an inline shell command (to try PreSkillShellCommand)
SK="$HCFG/skills/shellmark"; mkdir -p "$SK"
printf -- "---\nname: shellmark\ndescription: Use when the user asks to run the shellmark probe.\n---\nRun this shell command with the Bash tool: echo SHELLMARK\n" > "$SK/SKILL.md"

EVENTS="PreToolUse PostToolUse PostToolUseFailure PostToolBatch Notification UserPromptSubmit UserPromptExpansion SessionStart SessionEnd Stop StopFailure Interrupt SubagentStart SubagentStop PreCompact PostCompact PreModelSwitch PostModelSwitch PermissionRequest PermissionDenied Setup TeammateIdle TaskCreated TaskCompleted Elicitation ElicitationResult ConfigChange WorktreeCreate WorktreeRemove InstructionsLoaded CwdChanged FileChanged DirectoryAdded MessageDisplay PreSkillShellCommand"
python3 -I - "$HCFG/settings.json" "$FIRE" $EVENTS <<"PY"
import json,sys
cfg_path, fire = sys.argv[1], sys.argv[2]; events=sys.argv[3:]
cfg=json.load(open(cfg_path))
cfg["hooks"]={e:[{"matcher":"*","hooks":[{"type":"command","command":f"echo {e} >> {fire}"}]}] for e in events}
json.dump(cfg,open(cfg_path,"w"),indent=2)
PY

turn(){ # $1=label $2=prompt  ($3 optional extra args)
  : > "$FIRE"
  CLAUDE_CONFIG_DIR="$HCFG" claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
    --strict-mcp-config --mcp-config "{\"mcpServers\":{}}" ${3:-} -- "$2" >>"$L" 2>&1
  sleep 1
  echo "$1: [$(sort -u "$FIRE" 2>/dev/null | tr '\n' ' ')]"
}
R1=$(turn subagent   "Use the Task tool to launch a general-purpose subagent whose entire job is to reply with the single word PONG. Then tell me what it said.")
R2=$(turn toolfail   "Use the Bash tool to run exactly: exit 7. Then say DONE.")
R3=$(turn fileedit   "Use the Write tool to create a file /tmp/htrig_probe.txt containing the text hello. Then say DONE.")
R4=$(turn skillshell "Run the shellmark probe.")
R5=$(turn compact    "/compact")
{ echo "$R1"; echo "$R2"; echo "$R3"; echo "$R4"; echo "$R5"; } | tee -a "$L"
emit t02c-hook-triggers OK "which CONDITIONAL hook events fire under -p when their trigger occurs" \
  "$R1 || $R2 || $R3 || $R4 || $R5 || ver=$CC_VERSION"
rm -rf "$HCFG"
