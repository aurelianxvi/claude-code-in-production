#!/usr/bin/env bash
# t21 — HTTP (streamable-http) MCP transport under -p: connect + tool call.
source ~/overnight/lib.sh
URL="http://127.0.0.1:8765/mcp"
MCPJSON="{\"mcpServers\":{\"httpmini\":{\"type\":\"http\",\"url\":\"$URL\"}}}"
L=/tmp/t21.jsonl
claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  --strict-mcp-config --mcp-config "$MCPJSON" \
  -- "Call the zzhttp tool with x=42 and report exactly what it returns." > "$L" 2>/tmp/t21.err
python3 -I - "$L" <<'PY'
import json,sys
servers="null"; tools=[]; result=""; ierr="?"; toolcalled=False
for ln in open(sys.argv[1],encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="system" and o.get("subtype")=="init":
        servers=json.dumps(o.get("mcp_servers")); tools=[t for t in (o.get("tools") or []) if "httpmini" in t]
    if o.get("type")=="result": result=o.get("result") or ""; ierr=o.get("is_error")
    if o.get("type")=="assistant":
        for b in (o.get("message",{}).get("content") or []):
            if b.get("type")=="tool_use" and "zzhttp" in str(b.get("name","")): toolcalled=True
print(f"servers={servers}")
print(f"http_tools={tools}")
print(f"tool_use_seen={toolcalled}")
print(f"is_error={ierr} result={result[:120]!r}")
PY
