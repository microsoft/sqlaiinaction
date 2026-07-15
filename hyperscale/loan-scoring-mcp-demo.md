# AI Loan Scoring via SQL MCP Server

**Demo:** Vector Search + Phi-4 Risk Assessment — called through a standard MCP tool interface  
**Target:** `zavafinsql.database.windows.net / zavalending`  
**MCP Server:** Data API builder (DAB) 1.7.83 on Azure Container Apps  
**Endpoint:** `https://zava-loan-mcp.victoriouswave-530e4bbb.eastus.azurecontainerapps.io/mcp`

---

## The Story

Art Vandelay of Vandelay Industries applies for a $150,000 small business loan to expand his import/export operation. The SQL engine scores the loan using vector search to find similar historical loans, then calls Phi-4 to generate a human-readable risk narrative. The entire flow is surfaced through MCP — the same protocol GitHub Copilot, VS Code, and AI agents use to call tools.

**One Engine. One SQL. Any surface.**

---

## Demo Sequence

### Step 0 — Discover Available Tools (MCP Handshake)

Before calling any tool, the MCP client (GitHub Copilot, VS Code, an AI agent) connects to the server endpoint and asks: **"What can you do?"**

**MCP Tool:** `describe_entities`  
**Request:** *(no parameters — just "tell me what tools you have")*

```json
{
  "entities": [
    {
      "name": "Applicants",
      "description": "Loan applicants (customers and prospects). Contains financial profile including annual income, credit score, debt-to-income ratio, employment status, and region.",
      "permissions": ["READ"]
    },
    {
      "name": "LoanApplications",
      "description": "Incoming loan applications in the real-time pipeline. Each application has a status (Pending, Scoring, Decided, Expired) and links to an applicant. Filter by Status eq 'Pending' to find applications awaiting scoring.",
      "permissions": ["READ"]
    },
    {
      "name": "LoanDecisions",
      "description": "AI-generated loan scoring decisions with explainable narratives. Each decision includes a risk score (0-100), risk category (Low/Medium/High/Critical), decision (Approved/ConditionallyApproved/Denied/ManualReview), AI-generated narrative, and tamper-detection audit hash.",
      "permissions": ["READ"]
    },
    {
      "name": "LoanHistory",
      "description": "Historical loan applications with outcomes. Contains 12M+ records used for vector similarity search during AI scoring.",
      "permissions": ["READ"]
    },
    {
      "name": "ScoreLoan",
      "description": "Execute the AI-powered loan scoring procedure. Finds semantically similar historical loans via DiskANN vector search over 12M narrative embeddings, calls Phi-4 for risk assessment, and stores an auditable decision with tamper-detection hash. Requires ApplicationId (BIGINT). Optional ModelVersion parameter defaults to 'Phi-4'.",
      "parameters": [
        {"name": "ApplicationId", "required": false, "default": "1"},
        {"name": "ModelVersion", "required": false, "default": "Phi-4"}
      ],
      "permissions": ["EXECUTE"]
    }
  ],
  "count": 5
}
```

> **This is the key insight.** The MCP client didn't need a custom SDK, a REST API spec, or a GraphQL schema. It asked one question and learned:
> - There are 4 read-only entities (Applicants, LoanApplications, LoanDecisions, LoanHistory)  
> - There is 1 executable action (ScoreLoan) with typed parameters and a rich description
> - The descriptions are detailed enough for an AI agent to reason about which tool to call and when
>
> **How does Copilot know to use this server?** A single entry in `.vscode/mcp.json`:
> ```json
> {
>   "servers": {
>     "zavalending-sql-mcp-azure": {
>       "type": "http",
>       "url": "https://zava-loan-mcp.victoriouswave-530e4bbb.eastus.azurecontainerapps.io/mcp"
>     }
>   }
> }
> ```
> That's it. One URL. The MCP protocol handles discovery, schema, and invocation.
>
> **But how does Copilot match your prompt to this server?** This is the part people miss. The discovery in Step 0 doesn't happen when you type a prompt — it happens **before you type anything.** When VS Code starts (or when `mcp.json` changes), it:
>
> 1. Reads `.vscode/mcp.json` and finds the server URL
> 2. Connects and calls `describe_entities` automatically
> 3. Registers the returned tools into Copilot's available tool list — with their names, descriptions, and parameters
>
> So by the time you type *"score Art Vandelay's loan"*, Copilot already has `ScoreLoan` in its tool inventory with the description *"Execute the AI-powered loan scoring procedure. Finds semantically similar historical loans via DiskANN vector search..."* It matches your natural language intent to that description — no routing code, no if-else chains, no API gateway. The LLM just reads the descriptions and picks the right tool.
>
> **The implication for database developers:** The quality of your entity descriptions in the DAB config directly determines how well AI agents can use your database. Write descriptions for an AI reader, not just a human one. The `ScoreLoan` description above tells an agent *what it does*, *how it works* (vector search + Phi-4), *what it needs* (ApplicationId), and *what it returns* — all in plain text. That text IS your API documentation, your SDK, and your routing logic, all in one.

---

### Step 1 — Read the Pending Application

**MCP Tool:** `read_records` → `LoanApplications`  
**Filter:** `ApplicationId eq 1`

```json
{
  "ApplicationId": 1,
  "LoanType": "SmallBusiness",
  "RequestedAmount": 150000.00,
  "LoanPurpose": "Import/export business expansion - Vandelay Industries specializes in importing and exporting fine latex products and long matches",
  "Status": "Pending"
}
```

> Art Vandelay's loan application is waiting to be scored.

---

### Step 2 — Confirm No Prior Decision

**MCP Tool:** `read_records` → `LoanDecisions`  
**Filter:** `ApplicationId eq 1`

```json
{
  "value": []
}
```

> Clean slate — no previous AI scoring decision exists.

---

### Step 3 — Score the Loan (Vector Search + Phi-4)

**MCP Tool:** `execute_entity` → `ScoreLoan`  
**Request Body:** `{"ApplicationId": 1}`

```json
{
  "Applicant": "Art Vandelay",
  "LoanType": "SmallBusiness",
  "RequestedAmount": "$150,000.00",
  "RiskScore": 25.00,
  "RiskCategory": "Low",
  "Decision": "Approved",
  "ApprovedAmount": "$150,000.00",
  "InterestRate": 5.99,
  "AIRiskNarrative": "The applicant, Vandelay Industries, seeks a $150,000 loan for business expansion in the import/export sector, which aligns with the manufacturing expansion seen in similar loans. The applicant's strong financial profile, with a high credit score of 780 and a low debt-to-income ratio of 0.15, mirrors successful cases like Loan 69 and Loan 20. Key risk factors include the higher requested amount compared to most historical loans, but the applicant's income and credit metrics are robust. Given the low default risk and favorable financial indicators, approval is recommended.",
  "SimilarLoansAnalyzed": 10,
  "SimilarLoanApprovalRate": "10.00%",
  "SimilarLoanAvgDefaultRate": 0.0633,
  "ProcessingTimeMs": 6899
}
```

> **What just happened inside the SQL engine:**
> 1. Retrieved application details and applicant profile (credit score 780, DTI 0.15)
> 2. Built a search prompt from the loan attributes
> 3. Generated an embedding via `AI_GENERATE_EMBEDDINGS` (Azure AI Services)
> 4. Ran `VECTOR_SEARCH` with DiskANN index to find 10 semantically similar historical loans
> 5. Called Phi-4 via `sp_invoke_external_rest_endpoint` to generate the risk narrative
> 6. Stored the auditable decision with SHA-256 tamper-detection hash
> 7. Returned the result — all in ~7 seconds

---

### Step 4 — Read the Stored Decision

**MCP Tool:** `read_records` → `LoanDecisions`  
**Filter:** `ApplicationId eq 1`

```json
{
  "ApplicationId": 1,
  "RiskScore": 25.00,
  "RiskCategory": "Low",
  "Decision": "Approved",
  "ApprovedAmount": 150000.00,
  "ApprovedRate": 5.99,
  "Narrative": "The applicant, Vandelay Industries, seeks a $150,000 loan for business expansion in the import/export sector, which aligns with the manufacturing expansion seen in similar loans. The applicant's strong financial profile, with a high credit score of 780 and a low debt-to-income ratio of 0.15, mirrors successful cases like Loan 69 and Loan 20. Key risk factors include the higher requested amount compared to most historical loans, but the applicant's income and credit metrics are robust. Given the low default risk and favorable financial indicators, approval is recommended.",
  "ModelVersion": "Phi-4"
}
```

> The decision is persisted, auditable, and explainable. The narrative references the applicant's actual business context and similar historical patterns.

---

### Step 5 — Verify Application Status

**MCP Tool:** `read_records` → `LoanApplications`  
**Filter:** `ApplicationId eq 1`

```json
{
  "ApplicationId": 1,
  "Status": "Decided"
}
```

> Status moved from `Pending` → `Scoring` → `Decided` automatically.

---

## Architecture

```
┌─────────────────────────────────────────────────────┐
│  GitHub Copilot / VS Code / AI Agent                │
│  (MCP Client)                                       │
└──────────────────┬──────────────────────────────────┘
                   │ MCP Protocol (JSON-RPC 2.0)
                   ▼
┌─────────────────────────────────────────────────────┐
│  Data API builder (DAB) 1.7.83                      │
│  Azure Container Apps                               │
│  MCP Server — tools/call interface                  │
└──────────────────┬──────────────────────────────────┘
                   │ TDS (SQL)
                   ▼
┌─────────────────────────────────────────────────────┐
│  Azure SQL Hyperscale — zavalending                 │
│                                                     │
│  ┌─────────────────────────────────────────────┐    │
│  │ usp_ScoreLoanApplication                    │    │
│  │                                             │    │
│  │  1. Read LoanApplications + Applicants      │    │
│  │  2. AI_GENERATE_EMBEDDINGS (search prompt)  │    │
│  │  3. VECTOR_SEARCH (DiskANN, cosine, top 10) │    │
│  │  4. Aggregate risk metrics                  │    │
│  │  5. sp_invoke_external_rest_endpoint → Phi-4│    │
│  │  6. INSERT LoanDecisions (with audit hash)  │    │
│  │  7. UPDATE LoanApplications.Status          │    │
│  └─────────────────────────────────────────────┘    │
│                                                     │
│  ┌──────────────┐  ┌───────────────────────────┐    │
│  │ DiskANN Index│  │ Azure AI Services         │    │
│  │ (Embeddings) │  │ text-embedding-3-large    │    │
│  └──────────────┘  │ Phi-4 (chat completions)  │    │
│                    └───────────────────────────┘    │
└─────────────────────────────────────────────────────┘
```

## Key Technologies

| Technology | Role |
|---|---|
| **Azure SQL Hyperscale** | 192 vCore database — stores applicants, loans, decisions, and vector embeddings |
| **VECTOR(3072, float16)** | Native vector type for loan narrative embeddings |
| **DiskANN Index** | Approximate nearest neighbor search — finds similar historical loans |
| **AI_GENERATE_EMBEDDINGS** | In-engine embedding generation via Azure AI Services |
| **VECTOR_SEARCH** | T-SQL vector similarity search with cosine metric |
| **sp_invoke_external_rest_endpoint** | Calls Phi-4 for risk narrative generation |
| **Data API builder (DAB)** | SQL → MCP bridge — exposes stored procedures as MCP tools |
| **MCP (Model Context Protocol)** | Standard protocol for AI tool invocation — same interface for Copilot, agents, apps |

## The "One Engine" Proof

The same `usp_ScoreLoanApplication` stored procedure powers:
- **This MCP demo** — called via Copilot chat through DAB
- **Demo 3** — called directly via sqlsim during the SQL and AI for Developers in Action keynote
- **Demo 8** — the callback climax, same query reappears on a different surface
- **Azure AI Foundry Agent** — the Zava Loan Scoring Agent calls the same procedure

One engine. One SQL. Any surface.
