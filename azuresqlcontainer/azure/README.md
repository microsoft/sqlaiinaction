# Taking the demo to Azure

The [`local/`](../local/) demo runs the whole thing on a laptop — SQL in a
container, embeddings + chat from in-container Ollama. This folder is the **map
for moving that same demo to Azure**: the database to **Azure SQL Hyperscale**
and the AI to **Azure OpenAI** (optionally behind **API Management** as a GenAI
gateway).

The point holds on both sides: **same row, same `dab-config.json`, same stored
procedures, same MCP tools, same agent, same Blazor page.** Only the model
endpoints change — which is exactly what the demo's closing beat shows.

---

## Architecture

**Local — everything on the laptop:**

![Local architecture](../resources/sql-architecture.svg)

**Azure — same shape, cloud backend:**

![Azure architecture](../resources/sql-architecture-azure.svg)

Same boxes, same arrows. The database, the DAB gateway, the MCP tools, and the
agent are unchanged; only the two AI endpoints (embeddings + chat) move from
in-container Ollama to Azure OpenAI.

---

## How this shows up in the demo — Beat 5 (local vs cloud)

Beats 1–4 run entirely local. **Beat 5** is the "so how do I take this to
production?" close, and it uses exactly the two artifacts in this folder:

1. **Show the two architecture diagrams** above — local, then Azure. Narrate that
   the only things that move are the embeddings model and the chat endpoint.
2. **Open the two mitigation procs side by side** — the local proc
   [`../local/build/sqlscripts/04a_proc_generate_mitigation.sql`](../local/build/sqlscripts/04a_proc_generate_mitigation.sql)
   and the cloud proc [`sqlscripts/04a_proc_generate_mitigation.sql`](sqlscripts/04a_proc_generate_mitigation.sql).
   Same proc name, same parameters, same `ProposedMitigation` writeback — only
   the `sp_invoke_external_rest_endpoint` **URL + credential** differ.
3. **Show the two `EXTERNAL MODEL` definitions** — local `OllamaMxbai` vs cloud
   `AoaiTextEmbed3Small` ([`sqlscripts/03_external_model.sql`](sqlscripts/03_external_model.sql)).
   Same DDL shape; the `LOCATION`, `API_FORMAT`, and credential change.

The audience reads two URLs and one proc body: **same code, cloud backend.**

### Mitigation trust boundary

Both mitigation procedures serialize incident notes, retrieved context, and
caller-reported diagnostics into a JSON data document separate from system
instructions. `DiagnosticsJson` must be a JSON object; it is not independently
authenticated telemetry. Model output remains untrusted, advisory JSON stored
in `ProposedMitigation`, never executed as SQL. An authorized operator must
validate evidence and review every action before applying it. Prompt boundaries
reduce ambiguity but do not guarantee immunity to prompt injection.

The local [`Test-AgentPath.ps1`](../local/diagnostics/Test-AgentPath.ps1) harness
exposes and approves only its six required MCP tools, with shell and file writes
denied. It does not grant blanket tool approval.

Regression tests: run the local diagnostics
[`Test-AgentPath.Tests.ps1`](../local/diagnostics/Test-AgentPath.Tests.ps1) and
[`Test-MitigationPrompt.Tests.ps1`](../local/diagnostics/Test-MitigationPrompt.Tests.ps1)
with Pester in PowerShell 7. The former mocks the CLI and HTTP; the latter needs
SQL Server 2025 on localhost with Windows authentication and the `SqlServer`
module. SQL tests use session-local temp tables only and make no model calls.

---

## What changes — and what doesn't

| Stays identical | Changes for Azure |
|---|---|
| Schema + corpus (`IncidentArchive`, `Runbook`, …) | `EXTERNAL MODEL` — Ollama → Azure OpenAI |
| `dab-config.json`, the REST + MCP surface | `sp_invoke_external_rest_endpoint` chat URL + credential |
| The MCP tools + the `live-site-sql` agent | Embedding width — `vector(1024)` → `vector(1536)` |
| The Blazor On-Call Console | Auth — SA/SQL login → Entra ID **managed identity** |

Two strings per call site plus a column width. That's the lift.

| Tier | Local | Azure |
|---|---|---|
| Database | Azure SQL container | **Azure SQL Hyperscale** (vector + JSON, preview features on) |
| Embeddings | Ollama `mxbai-embed-large` (1024-dim) | **Azure OpenAI** `text-embedding-3-small` (1536-dim) |
| Chat | Ollama `phi4-mini` via Caddy | **Azure OpenAI** `gpt-4o-mini` |
| Gateway (optional) | — | **APIM** GenAI gateway — content safety, token limits, token metrics |
| App / DAB | Aspire AppHost on the laptop | Container Apps (DAB) + Static Web Apps / App Service (Blazor) |

---

## Step by step: move it to Azure

1. **Provision Azure SQL Hyperscale.** A logical server + a Hyperscale database.
   Turn on the vector/JSON preview surface
   (`ALTER DATABASE SCOPED CONFIGURATION SET PREVIEW_FEATURES = ON`), same as the
   local [`00_setup.sql`](../local/build/sqlscripts/00_setup.sql). Give the logical
   server a **system-assigned managed identity**.
2. **Provision Azure OpenAI.** Deploy `text-embedding-3-small` (embeddings) and
   `gpt-4o-mini` (chat).
3. **Grant the SQL managed identity** the **Cognitive Services User** role on the
   Azure OpenAI account — so SQL calls it with no keys.
4. *(Optional)* **Front Azure OpenAI with APIM** as a GenAI gateway:
   `llm-content-safety` (prompt shielding + Hate/Violence/… classifiers),
   `llm-token-limit` (TPM cap), `llm-emit-token-metric` (App Insights). APIM
   authenticates to Azure OpenAI with its own managed identity.
5. **Bind embeddings** — edit the placeholders in
   [`sqlscripts/03_external_model.sql`](sqlscripts/03_external_model.sql) and run it.
   It creates the managed-identity `DATABASE SCOPED CREDENTIAL`(s) and the
   `AoaiTextEmbed3Small` `EXTERNAL MODEL`.
6. **Bind chat** — edit the placeholders in
   [`sqlscripts/04a_proc_generate_mitigation.sql`](sqlscripts/04a_proc_generate_mitigation.sql)
   and run it. Same `usp_GenerateMitigation`; its `sp_invoke` now calls Azure
   OpenAI (directly, or through APIM).
7. **Deploy the rest** (schema, corpus, the other procs — the local
   [`build/sqlscripts/`](../local/build/sqlscripts/) set, with the embedding column
   widened to `vector(1536)`), then run the demo. The beats are identical; only
   the endpoints moved.

> These SQL scripts are **reference / teaching artifacts** — they run in any
> client (sqlcmd, SSMS, or the VS Code MSSQL extension) with **no SQLCMD mode**;
> just edit the `YOUR-AOAI…` / `YOUR-APIM…` placeholders first. The standalone
> Bicep + PowerShell deploy suite has been retired in favor of this guide;
> nothing here is wired to a specific subscription.

---

## The two SQL changes, side by side

### 1. `CREATE EXTERNAL MODEL` — Ollama → Azure OpenAI

Local ([`01_schema.sql`](../local/build/sqlscripts/01_schema.sql)):

```sql
CREATE EXTERNAL MODEL OllamaMxbai
WITH (
    LOCATION   = 'https://localhost:8444/v1/embeddings',
    API_FORMAT = 'OpenAI',
    MODEL_TYPE = EMBEDDINGS,
    MODEL      = 'mxbai-embed-large'
);
```

Azure ([`03_external_model.sql`](sqlscripts/03_external_model.sql)) — a
managed-identity credential + the Azure OpenAI endpoint:

```sql
CREATE DATABASE SCOPED CREDENTIAL [https://YOUR-AOAI.openai.azure.com]
    WITH IDENTITY = 'Managed Identity',
         SECRET   = '{"resourceid":"https://cognitiveservices.azure.com"}';

CREATE EXTERNAL MODEL AoaiTextEmbed3Small
    AUTHORIZATION dbo
    WITH (
        LOCATION   = 'https://YOUR-AOAI.openai.azure.com/openai/deployments/text-embedding-3-small/embeddings?api-version=2024-10-21',
        API_FORMAT = 'Azure OpenAI',
        MODEL_TYPE = EMBEDDINGS,
        MODEL      = 'text-embedding-3-small',
        CREDENTIAL = [https://YOUR-AOAI.openai.azure.com]
    );
```

`MODEL_TYPE = EMBEDDINGS` is the only legal value on both engines — chat never
goes through `EXTERNAL MODEL`.

### 2. `sp_invoke_external_rest_endpoint` (chat) — Caddy/Ollama → APIM/Azure OpenAI

`usp_GenerateMitigation` is byte-identical except the chat URL and credential.
Three targets, one proc body:

| Target | Chat URL | Auth |
|---|---|---|
| **Local** | `https://localhost:8445/v1/chat/completions` (Caddy → Ollama `phi4-mini`) | none (localhost) |
| **Azure — direct** | `https://YOUR-AOAI.openai.azure.com/openai/deployments/gpt-4o-mini/chat/completions?api-version=2024-10-21` | managed-identity `DATABASE SCOPED CREDENTIAL` |
| **Azure — gateway** | `https://YOUR-APIM.azure-api.net/openai/deployments/gpt-4o-mini/chat/completions?api-version=2024-10-21` | SQL MI bearer forwarded to APIM; APIM re-auths to Azure OpenAI with its own MI |

---

## SQL scripts in this folder

| Script | Shows |
|---|---|
| [`03_external_model.sql`](sqlscripts/03_external_model.sql) | Cloud `CREATE EXTERNAL MODEL` + managed-identity `DATABASE SCOPED CREDENTIAL` (embeddings). |
| [`04a_proc_generate_mitigation.sql`](sqlscripts/04a_proc_generate_mitigation.sql) | Cloud `usp_GenerateMitigation` — `sp_invoke_external_rest_endpoint` against Azure OpenAI (direct or via APIM). |

Run them manually against your Hyperscale DB with `sqlcmd` (Entra ID auth), after
editing the placeholders:

```powershell
sqlcmd -S YOUR-SERVER.database.windows.net -d zavalivesitedb -G `
    -i sqlscripts/03_external_model.sql
```
