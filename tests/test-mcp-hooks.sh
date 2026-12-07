#!/usr/bin/env bash
# MCP / plugins / hooks under -p: do hooks fire headless, does --bare skip them, zero-MCP default.
set -u; cd "$(dirname "$0")"; source ./lib.sh
M="$TEST_MODEL"
tok(){ echo "\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"}"; }

echo "## MCP/HOOKS"

# MC1: zero-MCP default in an isolated dir (no mcp config) — system/init should list no servers
C=$(mkcfg mc1 "{$(tok),\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}")
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "hi" --output-format stream-json --verbose --model "$M" </dev/null >mc1.jsonl 2>mc1.err
row MC1 "zero-MCP default: $(python3 -c "import json;
import sys
servers=None
for l in open('mc1.jsonl'):
    try: d=json.loads(l)
    except: continue
    if d.get('type')=='system' and d.get('subtype')=='init': servers=d.get('mcp_servers')
print('mcp_servers=',servers)")"

# MC2: SessionStart hook FIRES under plain -p? Hook writes a marker file.
C=$(mkcfg mc2 "{$(tok),\"permissions\":{\"defaultMode\":\"bypassPermissions\"},\"hooks\":{\"SessionStart\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"touch $WORK/mc2/HOOK_FIRED\"}]}]}}")
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "hi" --output-format json --model "$M" </dev/null >mc2.json 2>mc2.err
row MC2 "SessionStart hook under -p: marker=$([ -f "$C/HOOK_FIRED" ]&&echo FIRED||echo NOT_FIRED)"

# MC3: same hook under --bare should NOT fire
C=$(mkcfg mc3 "{$(tok),\"permissions\":{\"defaultMode\":\"bypassPermissions\"},\"hooks\":{\"SessionStart\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"touch $WORK/mc3/HOOK_FIRED\"}]}]}}")
# --bare needs API key or apiKeyHelper (no OAuth); use apiKeyHelper returning bogus just to get far enough to run hooks? bare runs hooks? docs say NO hooks in bare. Use --settings to pass hooks since bare ignores file hooks anyway.
CLAUDE_CONFIG_DIR="$C" ANTHROPIC_API_KEY="sk-ant-api03-BOGUS" tmo 60 claude --bare -p "hi" --output-format json --model "$M" </dev/null >mc3.json 2>mc3.err
row MC3 "SessionStart hook under --bare: marker=$([ -f "$C/HOOK_FIRED" ]&&echo FIRED||echo NOT_FIRED) (note: bare auth=bogus-key, run may 401 but hook timing is at start) exit=$?"

# MC4: PreToolUse hook that BLOCKS a Bash echo — does it fire and block under -p?
C=$(mkcfg mc4 "{$(tok),\"permissions\":{\"defaultMode\":\"bypassPermissions\"},\"hooks\":{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"echo '{\\\"hookSpecificOutput\\\":{\\\"hookEventName\\\":\\\"PreToolUse\\\",\\\"permissionDecision\\\":\\\"deny\\\",\\\"permissionDecisionReason\\\":\\\"blocked-by-test-hook\\\"}}'\"}]}]}}")
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "Use the Bash tool to run: echo SHOULD_BE_BLOCKED" --output-format json --model "$M" </dev/null >mc4.json 2>mc4.err
row MC4 "PreToolUse deny-hook under -p (bypass mode): denials=$(python3 -c "import json;print(len(json.load(open('mc4.json')).get('permission_denials',[])))" 2>/dev/null) result=$(jget mc4.json result|tr '\n' ' '|head -c 100)"

echo "## MCP/HOOKS notes"
echo "mc3.err:"; head -c 200 mc3.err 2>/dev/null; echo
