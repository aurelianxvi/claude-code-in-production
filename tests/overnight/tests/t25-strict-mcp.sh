#!/usr/bin/env bash
# t25 — --strict-mcp-config : only MCP servers from --mcp-config load; all other
# MCP configuration (project .mcp.json etc.) is ignored.
# Secondary finding baked in: the project MCP location that loads headlessly is
# .mcp.json — a project .claude/settings.json "mcpServers" block does NOT load
# under -p (verified: it never appears in init mcp_servers[]).
HERE="$(cd "$(dirname "$0")" && pwd)"; source "$HERE/../lib.sh"
WORK="$CC_HOME/t25"; rm -rf "$WORK"; mkdir -p "$WORK"; cd "$WORK"

cat > srv.py <<'PY'
import sys,json
def send(o): sys.stdout.write(json.dumps(o)+"\n"); sys.stdout.flush()
for line in sys.stdin:
    line=line.strip()
    if not line: continue
    try: msg=json.loads(line)
    except: continue
    mid=msg.get("id"); m=msg.get("method")
    if m=="initialize":
        send({"jsonrpc":"2.0","id":mid,"result":{"protocolVersion":"2024-11-05",
              "capabilities":{"tools":{}},"serverInfo":{"name":"t25srv","version":"1"}}})
    elif m=="tools/list":
        send({"jsonrpc":"2.0","id":mid,"result":{"tools":[
            {"name":"ping","description":"p","inputSchema":{"type":"object","properties":{}}}]}})
    elif m=="tools/call":
        send({"jsonrpc":"2.0","id":mid,"result":{"content":[{"type":"text","text":"pong"}]}})
    elif mid is not None:
        send({"jsonrpc":"2.0","id":mid,"result":{}})
PY

echo "{\"mcpServers\":{\"frommcpjson\":{\"command\":\"python3\",\"args\":[\"$WORK/srv.py\"]}}}" > .mcp.json
echo "{\"mcpServers\":{\"fromflag\":{\"command\":\"python3\",\"args\":[\"$WORK/srv.py\"]}}}" > flag.json

names(){ python3 -I - "$1" <<'PY'
import json,sys
for ln in open(sys.argv[1],encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="system" and o.get("subtype")=="init":
        for s in o.get("mcp_servers",[]): print(s.get("name"),s.get("status"))
PY
}

claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  --mcp-config flag.json -- "say ok" >a.log 2>&1
A="$(names a.log | tr '\n' ';')"
claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  --mcp-config flag.json --strict-mcp-config -- "say ok" >b.log 2>&1
B="$(names b.log | tr '\n' ';')"

OBS="no_strict=[$A] | strict=[$B]"
if echo "$A" | grep -q frommcpjson && echo "$A" | grep -q fromflag \
   && echo "$B" | grep -q fromflag && ! echo "$B" | grep -q frommcpjson; then
  emit t25-strict-mcp MATCH "--strict-mcp-config loads only --mcp-config servers; project .mcp.json ignored (settings.json mcpServers not loaded headlessly)" "$OBS"
else
  emit t25-strict-mcp UNKNOWN "--strict-mcp-config scoping (see observed)" "$OBS"
fi
