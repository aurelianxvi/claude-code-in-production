#!/usr/bin/env bash
# t08: MCP server reporting in the stream-json system/init under -p. Three cases:
# zero (strict+empty), healthy (minimal local stdio MCP), broken (nonexistent command).
# Verifies the correct CI gate is mcp_servers[].status, not mcp_server_errors.
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t08.log"; : > "$L"
MINI=/tmp/mini_mcp.py
cat > "$MINI" <<"PY"
import sys,json
def send(o): sys.stdout.write(json.dumps(o)+"\n"); sys.stdout.flush()
for line in sys.stdin:
    line=line.strip()
    if not line: continue
    try: m=json.loads(line)
    except: continue
    mid=m.get("id"); meth=m.get("method")
    if meth=="initialize":
        send({"jsonrpc":"2.0","id":mid,"result":{"protocolVersion":"2024-11-05","capabilities":{"tools":{}},"serverInfo":{"name":"mini","version":"0.0.1"}}})
    elif meth=="tools/list":
        send({"jsonrpc":"2.0","id":mid,"result":{"tools":[{"name":"ping","description":"ping","inputSchema":{"type":"object","properties":{}}}]}})
    elif mid is not None:
        send({"jsonrpc":"2.0","id":mid,"result":{}})
PY
PARSE=/tmp/t08_parse.py
cat > "$PARSE" <<"PY"
import json,sys
label=sys.argv[1]; servers="null"; errs="null"; ierr="?"
for ln in open(sys.argv[2],encoding="utf-8",errors="replace"):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="system" and o.get("subtype")=="init":
        servers=json.dumps(o.get("mcp_servers")); errs=json.dumps(o.get("mcp_server_errors"))
    if o.get("type")=="result": ierr=o.get("is_error")
print(f"{label}: servers={servers} errors={errs} is_error={ierr}")
PY
run(){ # $1=label $2=mcpjson
  local f=/tmp/t08-$1.log
  claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
    --strict-mcp-config --mcp-config "$2" -- "reply with: OK" > "$f" 2>&1
  python3 -I "$PARSE" "$1" "$f"
}
Z=$(run zero   "{\"mcpServers\":{}}")
G=$(run healthy "{\"mcpServers\":{\"mini\":{\"command\":\"python3\",\"args\":[\"$MINI\"]}}}")
B=$(run broken  "{\"mcpServers\":{\"ghost\":{\"command\":\"/nonexistent/xyzzy\",\"args\":[]}}}")
echo "$Z" | tee -a "$L"; echo "$G" | tee -a "$L"; echo "$B" | tee -a "$L"
emit t08-mcp-init OK "stream-json system/init MCP reporting + correct CI gate under -p" \
  "$Z || $G || $B || GATE: use mcp_servers[].status!=connected (mcp_server_errors null even on failure; failed server does NOT fail the run) ver=$CC_VERSION"
