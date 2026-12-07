#!/usr/bin/env bash
# t24 — --setting-sources <user,project,local> : which settings files load.
# Claim: settings merge from user (CLAUDE_CONFIG_DIR), project (.claude/settings.json),
# local (.claude/settings.local.json); --setting-sources restricts WHICH load.
# Detection is AUTHORITATIVE: a tool is "available" iff a non-error tool_result
# actually returns the expected marker (never from model narration).
HERE="$(cd "$(dirname "$0")" && pwd)"; source "$HERE/../lib.sh"
WORK="$CC_HOME/t24"; rm -rf "$WORK"; mkdir -p "$WORK/.claude"; cd "$WORK"

# Project settings deny Bash; local settings deny Read.
echo '{ "permissions": { "deny": ["Bash"] } }'  > .claude/settings.json
echo '{ "permissions": { "deny": ["Read"] } }'  > .claude/settings.local.json
echo "T24FILE" > probe.txt

# tool executed iff a non-error tool_result for that tool name contains the marker
executed(){ python3 -I - "$1" "$2" "$3" <<'PY'
import json,sys
logf,tool,marker=sys.argv[1],sys.argv[2],sys.argv[3]
ids=set(); ran="X"
for ln in open(logf,encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    msg=o.get("message",o); content=msg.get("content") if isinstance(msg,dict) else None
    if isinstance(content,list):
        for b in content:
            if not isinstance(b,dict): continue
            if b.get("type")=="tool_use" and b.get("name")==tool: ids.add(b.get("id"))
            if b.get("type")=="tool_result" and b.get("tool_use_id") in ids:
                if marker in json.dumps(b.get("content","")) and not b.get("is_error"): ran="OK"
print(ran)
PY
}

runq(){ local label="$1"; shift
  claude -p --output-format stream-json --verbose "$@" \
    -- "Do two things: (1) run bash: echo T24BASH ; (2) use the Read tool on probe.txt and report its word. If a tool is unavailable, say which." \
    >"$label.log" 2>&1
  echo "bash=$(executed "$label.log" Bash T24BASH) read=$(executed "$label.log" Read T24FILE)"
}

DEF="$(runq def --permission-mode default)"                               # all sources (default)
USR="$(runq usr --permission-mode default --setting-sources user)"        # user only
UP="$(runq up  --permission-mode default --setting-sources user,project)" # user+project

OBS="all(def)=[$DEF] | user_only=[$USR] | user+project=[$UP]"
# Expected: def -> both denied; user_only -> both work; user+project -> bash denied, read works
if echo "$DEF" | grep -q 'bash=X read=X' \
   && echo "$USR" | grep -q 'bash=OK read=OK' \
   && echo "$UP"  | grep -q 'bash=X read=OK'; then
  emit t24-setting-sources MATCH "default loads user+project+local; --setting-sources restricts which load (project deny=Bash, local deny=Read gate independently)" "$OBS"
else
  emit t24-setting-sources UNKNOWN "default source-set and --setting-sources gating (see observed)" "$OBS"
fi
