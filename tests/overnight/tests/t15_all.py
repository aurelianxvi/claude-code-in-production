import anyio
from claude_agent_sdk import (query, tool, create_sdk_mcp_server, ClaudeAgentOptions,
    ClaudeSDKClient, HookMatcher, AssistantMessage, UserMessage, ResultMessage, TextBlock,
    ToolResultBlock, PermissionResultAllow, PermissionResultDeny)
OUT=[]
def rec(id,verdict,detail): OUT.append(f"SUBTEST|{id}|{verdict}|{detail}")

# a: in-process MCP tool invoked by model
CA={"n":0}
@tool("add_markers","Add two integers",{"a":int,"b":int})
async def add_markers(args):
    CA["n"]+=1; return {"content":[{"type":"text","text":f"SUM={args['a']+args['b']}"}]}
async def a():
    srv=create_sdk_mcp_server("mk","1.0.0",[add_markers])
    o=ClaudeAgentOptions(mcp_servers={"mk":srv},allowed_tools=["mcp__mk__add_markers"],
        permission_mode="bypassPermissions",max_turns=4)
    f=""
    async for m in query(prompt="Use add_markers to add 2024 and 1, then state the SUM.",options=o):
        if isinstance(m,ResultMessage): f=m.result or f
    rec("t15a_inproc_mcp_tool","PASS" if (CA["n"]>=1 and "2025" in f) else "FAIL",f"calls={CA['n']} result={f[:60]!r}")

# b: can_use_tool NOT consulted for built-in in headless default (auto-allow)
S1={"t":[]}
async def g1(tn,ti,ctx):
    S1["t"].append(tn); return PermissionResultDeny(message="x") if tn=="Bash" else PermissionResultAllow()
async def b():
    o=ClaudeAgentOptions(can_use_tool=g1,permission_mode="default",max_turns=4)
    f=""
    async for m in query(prompt="Run `echo ZZB` with the Bash tool.",options=o):
        if isinstance(m,ResultMessage): f=m.result or f
    # expected finding: callback NOT consulted, Bash ran
    v="PASS" if (S1["t"]==[] and "ZZB" in f) else "FAIL"
    rec("t15b_builtin_autoallow_headless",v,f"callback_saw={S1['t']} ran={'ZZB' in f}")

# c: ClaudeSDKClient multi-turn memory
async def c():
    o=ClaudeAgentOptions(permission_mode="bypassPermissions",max_turns=2)
    r2=""
    async with ClaudeSDKClient(options=o) as cl:
        await cl.query("Remember the codeword QUETZAL. Reply: stored")
        async for m in cl.receive_response():
            if isinstance(m,ResultMessage): pass
        await cl.query("What was the codeword? One word only.")
        async for m in cl.receive_response():
            if isinstance(m,ResultMessage): r2=m.result or r2
    rec("t15c_client_multiturn","PASS" if "QUETZAL" in (r2 or "").upper() else "FAIL",f"turn2={r2[:40]!r}")

# d: PreToolUse hook deny blocks Bash headless
FH={"n":0}
async def blk(inp,tid,ctx):
    FH["n"]+=1
    if inp.get("tool_name")=="Bash":
        return {"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"blocked-by-t15-hook"}}
    return {}
async def d():
    o=ClaudeAgentOptions(permission_mode="default",max_turns=4,
        hooks={"PreToolUse":[HookMatcher(matcher="Bash",hooks=[blk])]})
    deny_in_result=False
    async for m in query(prompt="Run `echo ZZD` with the Bash tool.",options=o):
        if isinstance(m,(AssistantMessage,UserMessage)):
            for b in m.content:
                if isinstance(b,ToolResultBlock) and "blocked-by-t15-hook" in str(getattr(b,"content","")):
                    deny_in_result=True
    # robust signal: hook fired AND the deny reason propagated into the Bash tool_result
    v="PASS" if (FH["n"]>=1 and deny_in_result) else "FAIL"
    rec("t15d_pretooluse_hook_deny",v,f"fired={FH['n']} deny_in_tool_result={deny_in_result}")

# e: can_use_tool DOES fire+deny for unlisted MCP tool headless
CE={"n":0}; S2={"t":[]}
@tool("mul","Multiply two ints",{"a":int,"b":int})
async def mul(args):
    CE["n"]+=1; return {"content":[{"type":"text","text":f"P={args['a']*args['b']}"}]}
async def g2(tn,ti,ctx):
    S2["t"].append(tn); return PermissionResultDeny(message="mcp-blocked") if tn.startswith("mcp__mk2__") else PermissionResultAllow()
async def e():
    srv=create_sdk_mcp_server("mk2","1.0.0",[mul])
    o=ClaudeAgentOptions(mcp_servers={"mk2":srv},can_use_tool=g2,permission_mode="default",max_turns=5)
    async for m in query(prompt="Use the mul tool to multiply 6 and 7.",options=o):
        if isinstance(m,ResultMessage): pass
    fired=any(t.startswith("mcp__mk2__") for t in S2["t"])
    v="PASS" if (fired and CE["n"]==0) else "FAIL"
    rec("t15e_canusetool_mcp_deny",v,f"saw={S2['t']} exec={CE['n']}")

async def main():
    for fn in (a,b,c,d,e):
        try: await fn()
        except Exception as ex:
            import traceback; traceback.print_exc()
            rec(fn.__name__,"ERROR",f"{type(ex).__name__}:{ex}")
    print("\n".join(OUT))
anyio.run(main)
