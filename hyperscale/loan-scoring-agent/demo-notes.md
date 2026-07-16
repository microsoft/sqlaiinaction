# Demo 10 — SQL MCP Server + Foundry Agent

## Show DAB is running and configured for MCP

### Step 1: Health endpoint in browser

Navigate to:
```
https://zava-loan-mcp.victoriouswave-530e4bbb.eastus.azurecontainerapps.io/health
```

Audience sees: `"mcp": true`, REST/GraphQL disabled, database healthy.
Talking point: "One config file, zero application code."

### Step 2: List MCP tools (PowerShell)

```powershell
$uri = "https://zava-loan-mcp.victoriouswave-530e4bbb.eastus.azurecontainerapps.io/mcp"

# Initialize the MCP session
$init = Invoke-RestMethod -Uri $uri -Method POST -ContentType "application/json" -Body '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"demo","version":"1.0"}}}' -ResponseHeadersVariable headers

# Get the session ID from response headers
$sessionId = $headers['Mcp-Session-Id'][0]

# List available tools
Invoke-RestMethod -Uri $uri -Method POST -ContentType "application/json" -Headers @{"Mcp-Session-Id"=$sessionId} -Body '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}'
```

Returns: `describe_entities`, `read_records`, `execute_entity` — proving the stored procedure is exposed as an MCP tool.

### Step 3: Flip to Foundry Agent

Open the agent in [ai.azure.com](https://ai.azure.com) and let it discover the tools via `describe_entities`.

**Prompts to use:**
1. "Show me all pending loan applications"
2. "Score loan application #1"
3. "What was the decision?"

Same `usp_ScoreLoanApplication` — different surface. "One engine."
