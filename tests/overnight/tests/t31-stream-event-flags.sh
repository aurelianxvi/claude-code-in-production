#!/usr/bin/env bash
# t31 — streaming-event flags (all require --output-format stream-json):
#   --include-hook-events   : emit hook lifecycle events into the stream
#   --prompt-suggestions    : after each turn, emit a prompt_suggestion message
#   --replay-user-messages  : (with --input-format stream-json) re-emit stdin user msgs on stdout
HERE="$(cd "$(dirname "$0")" && pwd)"; source "$HERE/../lib.sh"
WORK="$CC_HOME/t31"; rm -rf "$WORK"; mkdir -p "$WORK/.claude"; cd "$WORK"

# a PreToolUse hook (no-op, just so a hook event exists to surface)
cat > .claude/settings.json <<'JSON'
{ "hooks": { "PreToolUse": [ { "matcher": "Bash", "hooks": [ { "type": "command", "command": "true" } ] } ] } }
JSON

types(){ python3 -I - "$1" <<'PY'
import json,sys
from collections import Counter
c=Counter()
for ln in open(sys.argv[1],encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    c[o.get("type","?")]+=1
print(dict(c))
PY
}

# a) include-hook-events: run a Bash tool so the PreToolUse hook fires; hook events arrive
#    as system messages with subtype hook_started / hook_response.
claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  --setting-sources user,project --include-hook-events \
  -- "Run bash: echo T31" >hooks.log 2>&1
HOOK_SUBTYPES="$(python3 -I - hooks.log <<'PY'
import json,sys
subs=set()
for ln in open("hooks.log",encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="system" and o.get("subtype","").startswith("hook"):
        subs.add(o.get("subtype"))
print(",".join(sorted(subs)))
PY
)"

# b) prompt-suggestions: documented to emit a prompt_suggestion message after each turn
claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  --prompt-suggestions true -- "say T31B" >sugg.log 2>&1
SUGG_HIT="$(grep -oiE 'prompt_suggestion' sugg.log | head -1)"

# c) replay-user-messages: stream-json in + flag -> our user message echoed back on stdout
printf '%s\n' '{"type":"user","message":{"role":"user","content":[{"type":"text","text":"REPLAYME31"}]}}' \
 | claude -p --input-format stream-json --output-format stream-json --verbose \
   --permission-mode bypassPermissions --replay-user-messages >replay.log 2>&1
REPLAY_HIT="$(python3 -I - replay.log <<'PY'
import json,sys
hit="NO"
for ln in open("replay.log",encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="user" and "REPLAYME31" in json.dumps(o): hit="YES"
print(hit)
PY
)"

OBS="hook_subtypes=[$HOOK_SUBTYPES] | replay_user=$REPLAY_HIT | prompt_suggestion=${SUGG_HIT:-none}"
# core MATCH = the two reproducible flags
if echo "$HOOK_SUBTYPES" | grep -q hook_started && echo "$HOOK_SUBTYPES" | grep -q hook_response \
   && [ "$REPLAY_HIT" = "YES" ]; then
  emit t31-stream-event-flags MATCH "--include-hook-events emits system/hook_started+hook_response; --replay-user-messages echoes stdin user msgs on stdout" "$OBS"
else
  emit t31-stream-event-flags UNKNOWN "stream event flags (see observed)" "$OBS"
fi
# separate honest record for the flag that produced nothing headless
if [ -z "$SUGG_HIT" ]; then
  emit t31b-prompt-suggestions UNKNOWN "--prompt-suggestions documented to emit a prompt_suggestion msg after each turn" "accepted (no error) but NO prompt_suggestion message observed in headless single-turn -p, with bare flag or =true; likely SDK/interactive-only"
else
  emit t31b-prompt-suggestions MATCH "--prompt-suggestions emits a prompt_suggestion message after the turn" "hit=$SUGG_HIT"
fi
