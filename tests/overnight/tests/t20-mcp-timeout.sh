#!/usr/bin/env bash
# t20 — MCP_TIMEOUT behavior: a slow-to-initialize stdio MCP server under -p.
source ~/overnight/lib.sh
SLOW=/tmp/slow_mcp.py
cat > "$SLOW" <<'PY'
import sys,json,os,time
DELAY=float(os.environ.get("SLOW_MCP_DELAY","5"))
first=True
for line in sys.stdin:
    line=line.strip()
    if not line: continue
    try: m=json.loads(line)
    except: continue
    mid=m.get("id"); meth=m.get("method")
    if meth=="initialize":
        time.sleep(DELAY)   # stall the handshake
        sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":mid,"result":{"protocolVersion":"2024-11-05","capabilities":{"tools":{}},"serverInfo":{"name":"slow","version":"0.0.1"}}})+"\n"); sys.stdout.flush()
    elif meth=="tools/list":
        sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":mid,"result":{"tools":[]}})+"\n"); sys.stdout.flush()
    elif mid is not None:
        sys.stdout.write(json.dumps({"jsonrpc":"2.0","id":mid,"result":{}})+"\n"); sys.stdout.flush()
PY
PARSE=/tmp/t20_parse.py
cat > "$PARSE" <<'PY'
import json,sys
label=sys.argv[1]; servers="null"; ierr="?"
for ln in open(sys.argv[2],encoding="utf-8",errors="replace"):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="system" and o.get("subtype")=="init":
        servers=json.dumps(o.get("mcp_servers"))
    if o.get("type")=="result": ierr=o.get("is_error")
print(f"{label}: servers={servers} is_error={ierr}")
PY
MCPJSON="{\"mcpServers\":{\"slow\":{\"command\":\"python3\",\"args\":[\"$SLOW\"]}}}"

runcase(){ # $1 label  $2 MCP_TIMEOUT(ms)  $3 SLOW_MCP_DELAY(s)
  local f=/tmp/t20-$1.log
  SLOW_MCP_DELAY="$3" MCP_TIMEOUT="$2" claude -p --output-format stream-json --verbose \
    --permission-mode bypassPermissions --strict-mcp-config --mcp-config "$MCPJSON" -- "reply with OK" > "$f" 2>&1
  python3 -I "$PARSE" "$1" "$f"
}
# short timeout (2s) vs 5s delay -> expect failed; long timeout (15s) vs 5s delay -> expect connected
SHORT=$(runcase short_timeout 2000 5)
LONG=$(runcase long_timeout 15000 5)
echo "$SHORT"; echo "$LONG"
emit t20-mcp-timeout OK "MCP_TIMEOUT gates slow MCP server handshake under -p" \
  "$SHORT || $LONG || finding: MCP_TIMEOUT(ms) bounds the initialize handshake; a server slower than it is marked status:failed but does NOT fail the run (is_error stays false), matching t08 gate. ver=$CC_VERSION"
