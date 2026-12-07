#!/usr/bin/env bash
# t03: --input-format stream-json envelope. Feed a stream-json user message on stdin and record
# whether the documented envelope is accepted and produces a result.
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t03.log"; : > "$L"
ENV='{"type":"user","message":{"role":"user","content":[{"type":"text","text":"Reply with exactly: ENVOK"}]}}'
printf '%s\n' "$ENV" | claude -p --input-format stream-json --output-format stream-json --verbose \
  --permission-mode bypassPermissions --model sonnet >>"$L" 2>&1
got="$(python3 -I - "$L" <<'PY'
import json,sys
r=""
for ln in open(sys.argv[1],encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="result": r=o.get("result","") or ""
print(r[:120])
PY
)"
if echo "$got" | grep -q ENVOK; then
  emit t03-stream-json-in MATCH "stream-json input envelope: {type:user,message:{role,content:[{type:text,text}]}}" \
    "ACCEPTED on $CC_VERSION; result='$got'. Envelope confirmed (one JSON object per line on stdin; needs --verbose)."
else
  emit t03-stream-json-in UNKNOWN "stream-json input envelope shape was [DOC]-only" \
    "tried envelope, result='$got' (see $L) — envelope may differ on $CC_VERSION"
fi
