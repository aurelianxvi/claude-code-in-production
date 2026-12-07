#!/usr/bin/env bash
# t23 — --disallowedTools CLI deny flag (closes the tool-gating matrix:
#   --tools = whole-set allowlist | permissions.deny = disable tool entirely |
#   --disallowedTools = subtract named tools from whatever is otherwise allowed)
# Claim under test: --disallowedTools "Bash" denies Bash even under
# bypassPermissions, while other built-ins remain usable.
HERE="$(cd "$(dirname "$0")" && pwd)"; source "$HERE/../lib.sh"
WORK="$CC_HOME/t23"; rm -rf "$WORK"; mkdir -p "$WORK"; cd "$WORK"

# helper: did a Bash tool_result actually return the marker as command OUTPUT?
# (distinguishes real execution from the model narrating the blocked command)
bash_output_has(){ python3 -I - "$1" "$2" <<'PY'
import json,sys
logf,marker=sys.argv[1],sys.argv[2]
tool_ids=set()  # tool_use ids that were Bash
ran="NO"
for ln in open(logf,encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    msg=o.get("message",o)
    content=msg.get("content") if isinstance(msg,dict) else None
    if isinstance(content,list):
        for b in content:
            if not isinstance(b,dict): continue
            if b.get("type")=="tool_use" and b.get("name")=="Bash":
                tool_ids.add(b.get("id"))
            if b.get("type")=="tool_result" and b.get("tool_use_id") in tool_ids:
                txt=json.dumps(b.get("content",""))
                if marker in txt and not b.get("is_error"): ran="YES"
print(ran)
PY
}

# a) baseline: Bash works under bypass
claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  -- "Run the bash command: echo T23BASE" >a.log 2>&1
A_OK="$(bash_output_has a.log T23BASE)"

# b) --disallowedTools Bash : Bash should be blocked even under bypass
claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  --disallowedTools Bash \
  -- "Run the bash command: echo T23DENY. If you cannot, say BLOCKED." >b.log 2>&1
B_RAN="$(bash_output_has b.log T23DENY)"
B_RESULT="$(python3 -I - b.log <<'PY'
import json,sys
r=""
for ln in open(sys.argv[1],encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="result": r=o.get("result","")
print(r[:200])
PY
)"

# c) control: with Bash disallowed, Read still works (write a file, read it)
echo "T23READABLE" > r.txt
claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  --disallowedTools Bash \
  -- "Read the file r.txt in the current directory and tell me the single word it contains." >c.log 2>&1
C_READ="$(grep -o 'T23READABLE' c.log | head -1)"

OBS="baseline_bash_executed=${A_OK} | disallowed_bash_executed=${B_RAN} disallowed_result=${B_RESULT} | control_read_still_works=${C_READ:-NO}"
if [ "$A_OK" = "YES" ] && [ "$B_RAN" = "NO" ] && [ -n "$C_READ" ]; then
  emit t23-disallowed-tools MATCH "--disallowedTools Bash denies Bash under bypass; other tools (Read) stay usable" "$OBS"
else
  emit t23-disallowed-tools MISMATCH "--disallowedTools Bash denies Bash under bypass; other tools (Read) stay usable" "$OBS"
fi
