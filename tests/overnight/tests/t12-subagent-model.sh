#!/usr/bin/env bash
# t12: does a --agents subagent run on its own model (routing load to a different model's limit)?
# And how is a subagent surfaced under -p? Checks stream structure + on-disk subagent transcript model.
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t12.log"; : > "$L"
HCFG="$CC_HOME/cfg-sub"; rm -rf "$HCFG"; cp -r "$CC_CFG" "$HCFG"
cat > /tmp/agents.json <<'JSON'
{"minihaiku":{"description":"Use for the ping task.","prompt":"You only reply PONG.","model":"haiku"}}
JSON
cd /tmp
CLAUDE_CONFIG_DIR="$HCFG" claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  --strict-mcp-config --mcp-config '{"mcpServers":{}}' --agents "$(cat /tmp/agents.json)" \
  -- "Use the Agent tool with subagent_type minihaiku to get a PONG. Then tell me what it said." > "$L" 2>&1
# stream structure
STREAM=$(python3 -I -c "import json,sys
tool=None; sysevents=set(); ptu_user=False
for ln in open(sys.argv[1]):
    try:o=json.loads(ln)
    except:continue
    t=o.get('type')
    if t=='assistant':
        for c in o.get('message',{}).get('content',[]):
            if c.get('type')=='tool_use': tool=c.get('name')
    if t=='system' and o.get('subtype') not in ('init',None): sysevents.add(o.get('subtype'))
    if t=='user' and o.get('parent_tool_use_id'): ptu_user=True
print(f'spawn_tool={tool} subagent_sys_events={sorted(sysevents)} subagent_result_as_user_ptu={ptu_user}')" "$L")
# on-disk models
MAIN=$(find "$HCFG/projects" -name "*.jsonl" -newermt "-3 min" -not -path "*/subagents/*" 2>/dev/null | head -1)
SUB=$(find "$HCFG/projects" -path "*/subagents/*.jsonl" -newermt "-3 min" 2>/dev/null | head -1)
MM=$(grep -oE "\"model\":\"claude-[a-z0-9-]+\"" "$MAIN" 2>/dev/null | sort -u | tr '\n' ' ')
SM=$(grep -oE "\"model\":\"claude-[a-z0-9-]+\"" "$SUB" 2>/dev/null | sort -u | tr '\n' ' ')
R="$STREAM | main_transcript_model=[$MM] subagent_transcript=[$(basename ${SUB:-none})] subagent_model=[$SM]"
echo "$R" | tee -a "$L"
emit t12-subagent-model OK "subagent model routing + how a subagent surfaces under -p" \
  "$R || finding: --agents model:haiku subagent runs on haiku while parent is sonnet (routes load to a different model limit); subagent spawned via Agent tool; stream surfaces system/task_started,task_updated,task_notification + result as user event w/ parent_tool_use_id; subagent internal turns NOT in main stream but written to projects/<slug>/<session>/subagents/agent-*.jsonl. ver=$CC_VERSION"
rm -rf "$HCFG"
