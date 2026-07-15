# Loan Scoring Agent — SQL MCP Server + Azure AI Foundry

> **Parent Demo:** Demo 3 — "The Engine Knows: Vector Search + AI Scoring"  
> **Purpose:** Expose ZavaFin's loan scoring stored procedure as an MCP tool via SQL MCP Server (Data API Builder), deploy it to Azure Container Apps, and connect it to a Microsoft Foundry Agent that automates the entire loan decisioning workflow.

---

## Architecture

```
  ┌──────────────────────────────┐
  │     Azure AI Foundry         │
  │     (Foundry Agent)          │
  │                              │
  │  "Score loan application     │
  │   #42 for ZavaFin"           │
  │                              │
  │  Agent uses MCP tools:       │
  │  ① describe_entities         │
  │  ② read_records              │
  │  ③ execute_entity            │
  └──────────┬───────────────────┘
             │ MCP Protocol (Streamable HTTP)
             │
  ┌──────────▼───────────────────┐
  │  Azure Container Apps        │
  │  SQL MCP Server (DAB 1.7+)   │
  │                              │
  │  Entities exposed:           │
  │  • LoanApplications (read)  │
  │  • Applicants (read)        │
  │  • LoanDecisions (read)     │
  │  • LoanHistory (read)       │
  │  • ScoreLoan (execute)      │
  │                              │
  │  Port 5000 / /mcp endpoint  │
  └──────────┬───────────────────┘
             │ T-SQL (ODBC)
             │
  ┌──────────▼───────────────────┐
  │  Azure SQL Hyperscale        │
  │  zavafinsql.database.        │
  │  windows.net / zavalending   │
  │                              │
  │  usp_ScoreLoanApplication:   │
  │  • Vector search (DiskANN)   │
  │  • Phi-4 via REST endpoint   │
  │  • Auditable decision store  │
  └──────────────────────────────┘
```

---

## What the Agent Can Do

The Foundry Agent connects to the SQL MCP Server and gets access to these **six DML tools**:

| Tool | What It Does in This Demo |
|------|---------------------------|
| `describe_entities` | Agent discovers the schema — LoanApplications, Applicants, LoanDecisions, LoanHistory, and the ScoreLoan stored procedure |
| `read_records` | Agent queries pending applications, applicant profiles, historical loans, and previous scoring decisions |
| `execute_entity` | Agent calls `usp_ScoreLoanApplication` to trigger AI scoring — vector search + Phi-4 + auditable decision storage |
| `create_record` | Not used (locked down via RBAC — agent is read-only + execute) |
| `update_record` | Not used (locked down via RBAC) |
| `delete_record` | Not used (disabled globally) |

### Agent Workflow

A typical conversation with the Loan Scoring Agent:

1. **"Show me all pending loan applications"** → Agent calls `read_records` on `LoanApplications` with filter `Status eq 'Pending'`
2. **"What are the details for applicant #1?"** → Agent calls `read_records` on `Applicants` with filter `ApplicantId eq 1`
3. **"Score loan application #1"** → Agent calls `execute_entity` on `ScoreLoan` with parameter `ApplicationId=1`
4. **"What was the decision?"** → Agent calls `read_records` on `LoanDecisions` with filter `ApplicationId eq 1`
5. **"Show me the similar historical loans used"** → Agent calls `read_records` on `LoanHistory` to look up the similar loan IDs

---

## Components

| File | Purpose |
|------|---------|
| `README.md` | This file — architecture and overview |
| `dab-config.json` | DAB configuration defining entities, permissions, and MCP settings |
| `Dockerfile` | Container image based on DAB 1.7.83-rc prerelease |
| `deploy-sql-mcp-server.ps1` | End-to-end deployment script for Azure Container Apps |
| `foundry-agent-setup.md` | Step-by-step guide for configuring the Foundry Agent in Azure AI Foundry |
| `agent-instructions.txt` | System prompt for the Foundry Agent (paste into agent configuration) |

---

## Key Design Decisions

### Why SQL MCP Server (Not NL2SQL)?

SQL MCP Server uses an **NL2DAB** approach — not NL2SQL. The agent never writes raw SQL. Instead:

- **Typed CRUD**: `read_records` builds deterministic T-SQL via DAB's Query Builder
- **Stored procedures**: `execute_entity` calls `usp_ScoreLoanApplication` — the complex logic (vector search + Phi-4 + audit hash) stays in the database engine
- **RBAC enforcement**: The agent's role (`loan-scorer`) only permits read + execute — no create/update/delete

This is safer, more predictable, and auditable compared to letting an LLM generate arbitrary SQL.

### Why Azure Container Apps?

- **Serverless scaling**: 1-3 replicas, 0.5 CPU / 1 GB memory per replica
- **Secrets management**: Connection string stored as Container Apps secret
- **Health checks**: DAB provides `/health` endpoint for monitoring
- **External ingress**: MCP endpoint accessible from Azure AI Foundry

### Why the Stored Procedure Stays in the Database?

The `usp_ScoreLoanApplication` procedure does **four things** that must happen inside the engine:

1. **Vector search** — DiskANN index scan over 12M narrative embeddings (can't move this to the app tier)
2. **Phi-4 invocation** — `sp_invoke_external_rest_endpoint` using database-scoped credentials (secure, no key in config)
3. **Decision storage** — INSERT into `LoanDecisions` with `HASHBYTES` tamper detection
4. **Transaction atomicity** — All steps run in a single connection context

The agent doesn't need to understand any of this. It just calls `execute_entity` with an `ApplicationId`.

---

## Prerequisites

- Azure SQL Hyperscale database (`zavafinsql.database.windows.net / zavalending`) with Demo 2 + Demo 3 setup complete
- Azure AI Services account (`zavafinai`) with Phi-4 and embedding models deployed
- Azure Container Registry (will be created by deployment script)
- Azure Container Apps environment (will be created by deployment script)
- Azure AI Foundry project with access to a chat model (GPT-5-mini or equivalent)
- .NET 9+ SDK (for DAB CLI)
- Azure CLI

---

## Quick Start

```powershell
# 1. Deploy SQL MCP Server to Azure Container Apps
.\deploy-sql-mcp-server.ps1

# 2. Test the MCP endpoint
curl "https://<your-app>.azurecontainerapps.io/health"

# 3. Configure the Foundry Agent (see foundry-agent-setup.md)

# 4. Test in Azure AI Foundry Playground
#    "Show me all pending loan applications"
#    "Score loan application #1"
```

---

## Demo Story

> **"We built the engine — vector search, AI scoring, auditable decisions, all in T-SQL. Now we make it accessible to any AI agent. No custom API code. No middleware. Just a config file and a container."**

The Loan Scoring Agent demonstrates the **full stack**:
- **SQL Server 2025**: Vector search + AI scoring (the engine)
- **Data API Builder**: Entity abstraction + RBAC + MCP tools (the surface)
- **Azure Container Apps**: Scalable hosting (the infrastructure)
- **Azure AI Foundry**: Agent orchestration (the consumer)

From stored procedure to agent tool — zero application code required.
