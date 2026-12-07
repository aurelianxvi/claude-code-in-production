from mcp.server.fastmcp import FastMCP
mcp = FastMCP("httpmini", host="127.0.0.1", port=8765)

@mcp.tool()
def zzhttp(x: int) -> str:
    """Return a marker proving an HTTP MCP tool ran."""
    return f"ZZHTTP-OK-{x}"

if __name__ == "__main__":
    mcp.run(transport="streamable-http")
