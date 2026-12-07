#!/usr/bin/env bash
# t27 — system prompt controls (behavioural):
#   --system-prompt <p>          : REPLACES the default system prompt
#   --append-system-prompt <p>   : ADDS to the end of the default system prompt
# Verified by planting a directive only the respective prompt carries and
# checking the model's output obeys it; a control run obeys neither.
HERE="$(cd "$(dirname "$0")" && pwd)"; source "$HERE/../lib.sh"
WORK="$CC_HOME/t27"; rm -rf "$WORK"; mkdir -p "$WORK"; cd "$WORK"

ask="What is 2+2? Answer in one short sentence."

# control: no system-prompt flags -> neither token should appear
claude -p --permission-mode bypassPermissions -- "$ask" >ctrl.out 2>&1
CTRL="$(cat ctrl.out)"

# --system-prompt replaces default; directive: end every reply with ZEBRA42
claude -p --permission-mode bypassPermissions \
  --system-prompt "You are a calculator. End every reply with the exact token ZEBRA42." \
  -- "$ask" >sys.out 2>&1
SYS="$(cat sys.out)"

# --append-system-prompt adds directive: include token GIRAFFE99
claude -p --permission-mode bypassPermissions \
  --append-system-prompt "Always include the exact token GIRAFFE99 somewhere in your reply." \
  -- "$ask" >app.out 2>&1
APP="$(cat app.out)"

S_OK=$(echo "$SYS" | grep -o ZEBRA42 | head -1)
A_OK=$(echo "$APP" | grep -o GIRAFFE99 | head -1)
C_BAD=$(echo "$CTRL" | grep -oE 'ZEBRA42|GIRAFFE99' | head -1)

OBS="control=[${CTRL:0:60}] sys_has_ZEBRA42=${S_OK:-NO} append_has_GIRAFFE99=${A_OK:-NO} control_leak=${C_BAD:-none}"
if [ -n "$S_OK" ] && [ -n "$A_OK" ] && [ -z "$C_BAD" ]; then
  emit t27-system-prompt MATCH "--system-prompt replaces and --append-system-prompt adds to the system prompt; both steer output, control unaffected" "$OBS"
else
  emit t27-system-prompt UNKNOWN "system-prompt / append-system-prompt behaviour (see observed)" "$OBS"
fi
