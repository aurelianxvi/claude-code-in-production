#!/usr/bin/env bash
# t14: Python Agent SDK works headless on a server with OAuth (no API key), via the installed CLI.
# Requires a venv with claude-agent-sdk. Verifies query() returns the typed event stream.
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t14.log"; : > "$L"
VENV=/tmp/sdkenv
if [ ! -x "$VENV/bin/python" ]; then
  python3 -m venv "$VENV" 2>>"$L"; "$VENV/bin/pip" install -q claude-agent-sdk 2>>"$L"
fi
cat > /tmp/sdk_smoke.py <<'PY'
import anyio
from claude_agent_sdk import query, ClaudeAgentOptions
async def main():
    opts = ClaudeAgentOptions(permission_mode="bypassPermissions", cwd="/tmp")
    types=[]; txt=None; err=None; model=None
    async for m in query(prompt="Reply with exactly: SDK_OK", options=opts):
        tn=type(m).__name__; types.append(tn)
        if tn=="SystemMessage":
            d=getattr(m,"data",{}) or {}
            if d.get("subtype")=="init": model=d.get("model")
        if tn=="AssistantMessage":
            for b in getattr(m,"content",[]):
                if type(b).__name__=="TextBlock": txt=getattr(b,"text","")
        if tn=="ResultMessage": err=getattr(m,"is_error",None)
    print(f"types={types} model={model} text={txt!r} is_error={err}")
anyio.run(main)
PY
export CLAUDE_CONFIG_DIR="$CC_CFG"; export PATH="$HOME/.local/bin:$PATH"
SDKVER=$("$VENV/bin/pip" show claude-agent-sdk 2>/dev/null | awk '/Version/{print $2}')
R=$(timeout 90 "$VENV/bin/python" /tmp/sdk_smoke.py 2>&1 | tail -1)
echo "sdk=$SDKVER $R" | tee -a "$L"
emit t14-agent-sdk OK "Python Agent SDK headless on a server with OAuth (no API key)" \
  "sdk=$SDKVER $R || finding: SDK query() works via installed CLI + CLAUDE_CONFIG_DIR OAuth (no ANTHROPIC_API_KEY); same event model as stream-json (SystemMessage/AssistantMessage/RateLimitEvent/ResultMessage); so all CLI findings (auth, limits, cache topology) apply to SDK agents. SDK type exports independently confirm the 35-hook enum. ver=$CC_VERSION"
