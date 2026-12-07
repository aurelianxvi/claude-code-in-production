#!/usr/bin/env bash
# t32 — agent selection & subagent text forwarding:
#   --agents <json>   : define custom agents for the session
#   --agent <name>    : run the MAIN session AS that agent (its prompt steers output)
#   --forward-subagent-text : forward subagent text/thinking as messages w/ parent_tool_use_id
HERE="$(cd "$(dirname "$0")" && pwd)"; source "$HERE/../lib.sh"
WORK="$CC_HOME/t32"; rm -rf "$WORK"; mkdir -p "$WORK"; cd "$WORK"

AGENTS='{"marker-bot":{"description":"Test agent","prompt":"You must end every reply with the exact token OCTOPUS77."},"helper":{"description":"A helper","prompt":"You are a helper."}}'

# a) --agent marker-bot : the main session adopts that agent's prompt -> OCTOPUS77 in output
claude -p --permission-mode bypassPermissions \
  --agents "$AGENTS" --agent marker-bot \
  -- "What is 3+3? One short sentence." >sel.out 2>&1
SEL="$(cat sel.out)"
SEL_HIT="$(echo "$SEL" | grep -o OCTOPUS77 | head -1)"

# control: same agents defined but NOT selected -> default agent, no token
claude -p --permission-mode bypassPermissions \
  --agents "$AGENTS" \
  -- "What is 3+3? One short sentence." >ctrl.out 2>&1
CTRL_HIT="$(grep -o OCTOPUS77 ctrl.out | head -1)"

# b) --forward-subagent-text : ask the main agent to delegate; look for messages carrying
#    parent_tool_use_id (subagent text forwarded into the parent stream)
claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  --agents "$AGENTS" --forward-subagent-text \
  -- "Use the Task tool to launch the helper subagent and have it reply with the word PELICAN. Then tell me what it said." >fwd.log 2>&1
FWD_PTU="$(python3 -I - fwd.log <<'PY'
import json,sys
hit="NO"
for ln in open("fwd.log",encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    if "parent_tool_use_id" in json.dumps(o) and o.get("parent_tool_use_id"): hit="YES"
print(hit)
PY
)"

OBS="agent_selected_OCTOPUS77=${SEL_HIT:-NO} control_leak=${CTRL_HIT:-none} | forward_subagent_parent_tool_use_id=$FWD_PTU"
if [ -n "$SEL_HIT" ] && [ -z "$CTRL_HIT" ]; then
  emit t32-agent-select MATCH "--agent runs the main session as the named custom agent (its prompt steers output); control (defined-not-selected) unaffected" "$OBS"
else
  emit t32-agent-select UNKNOWN "--agent selection (see observed)" "$OBS"
fi
# forwarding recorded separately (depends on the model actually delegating)
emit t32b-forward-subagent "$( [ "$FWD_PTU" = "YES" ] && echo MATCH || echo UNKNOWN )" "--forward-subagent-text forwards subagent text with parent_tool_use_id" "parent_tool_use_id_present=$FWD_PTU (NO can mean the model declined to delegate in a single -p turn)"
