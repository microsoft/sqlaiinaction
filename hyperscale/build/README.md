# `ai/build/` — Deploy the AI capabilities

These scripts add **Narrative Search** (semantic vector search) and **AI Loan Scoring** to
an existing `ZavaLendingDB`. Run them in order against the primary database. They are
additive and non-destructive — they add columns, tables, an index, and stored procedures
on top of data that already exists.

The AI act is built on the base `ZavaLendingDB` (schema + seed) plus these additions — it
does **not** require the Act 2 (Scale) 192-vCore build. If you don't already have that base
database, deploy it first with [sql/basedeploy/](sql/basedeploy/).

---

## Prerequisites

1. **A `ZavaLendingDB` with the base schema + seed.** If the database arrived via a prior
   migration it already has this. Otherwise, deploy it with [sql/basedeploy/](sql/basedeploy/)
   (`Provision-Hyperscale.ps1` to create the Hyperscale DB, then `Deploy-Base.ps1`). It creates:
   - `Applicants`, `LoanHistory` (the ~100-row representative set, `LoanId` 1–100),
     `LoanApplications`, and an empty `LoanDecisions` table — left empty *on purpose* for
     Act 3 to fill.
   - No large data volume is required. Vector search here runs over ~100 richly-written
     loan narratives, so it works on any service tier.

2. **An Azure AI (Azure OpenAI) resource** with two model deployments:
   - `text-embedding-3-large` — for generating embeddings (step `01`).
   - `Phi-4` — for loan risk scoring (step `04`). **Deploy with adequate capacity** —
     GlobalStandard at `--sku-capacity 50` or higher. Capacity `1` (~1K TPM) throttles the
     scoring call and causes `Msg 31629 … exceeded the timeout value`. Create/raise it with:
     ```powershell
     az cognitiveservices account deployment create -g <rg> -n <account> `
       --deployment-name Phi-4 --model-name Phi-4 --model-version 7 `
       --model-format Microsoft --sku-name GlobalStandard --sku-capacity 50
     ```

3. **Endpoint + key wired into the scripts.** The scripts currently contain placeholder
   endpoints and keys. Replace them with your own before running — the master-key password
   and credential `api-key` in `sql/01-embeddings-setup.sql`, and the endpoint URL referenced
   there and in `sql/04-loan-scoring.sql`.

4. **Tooling.**
   - **[go-sqlcmd](https://learn.microsoft.com/sql/tools/sqlcmd/sqlcmd-utility)**
     (`winget install sqlcmd`) — required for the Entra `--authentication-method` flag used
     throughout. The classic ODBC `sqlcmd` does **not** support it. The `basedeploy` runners
     auto-detect the go-sqlcmd binary; for the manual `sqlcmd` calls below, make sure it's the
     one on your PATH.
   - **Azure CLI** with `az login` — needed for provisioning and for Entra auth
     (`ActiveDirectoryDefault` reuses your `az login` token).
   - **You must be the server's Microsoft Entra admin** to use the default Entra auth.
     `Provision-Hyperscale.ps1` sets the current signed-in user as admin automatically; if the
     DB came from a migration, set it yourself (`az sql server ad-admin create …`) or use
     `-AuthMethod SqlPassword`.

---

## Run order

| Step | Script | Creates |
|------|--------|---------|
| 0 | `sql/00-add-loan-narratives.sql` | `LoanHistory.LoanNarrative` column + text (rows 1–100) + a full-text catalog/index. This is the one bridge step — the narrative text Narrative Search will embed and search. |
| 1 | `sql/01-embeddings-setup.sql` | Master key, database-scoped credential, `CREATE EXTERNAL MODEL` (embeddings), the `LoanNarrativeEmbeddings` table, and the embeddings themselves via `AI_GENERATE_EMBEDDINGS`. |
| 2 | `sql/02-vector-index.sql` | The DiskANN `CREATE VECTOR INDEX` on the embedding column. |
| 3 | `sql/03-hybrid-search-procedure.sql` | `usp_HybridLoanSearch` — semantic search with `TOP (N) WITH APPROXIMATE` relational filtering. Powers **Narrative Search**. |
| 4 | `sql/04-loan-scoring.sql` | `AIOperationsLedger` (append-only ledger) + `usp_ScoreLoanApplication` — vector search + Phi-4 scoring via `sp_invoke_external_rest_endpoint`. Calls Azure AI **directly by default**; `@UseGateway = 1` routes through the optional APIM gateway. Powers **AI Loan Scoring**. |

After these run, work through [../demo/](../demo/) to execute the T-SQL behind
the two capabilities.

---

## `APIM/` — optional AI gateway (off by default)

`usp_ScoreLoanApplication` (step `04`) **defaults to calling Phi-4 directly** on your Azure
AI Services endpoint (`@UseGateway = 0`) — reusing the credential created in step `01`. No
APIM is required to run the demo.

Passing `@UseGateway = 1` instead routes the same call through an Azure API Management AI
gateway. The [APIM/](APIM/) subfolder holds the scripts that stand that gateway up
(subscription-key policy, optional content safety) and the T-SQL that creates the gateway
credential (`setup-gateway-demo.sql`, `10-ai-gateway-switch.sql`). Use it when you want
centralized key management, throttling, or content-safety filtering in front of the model.

> These scripts use `<your-apim-subscription-key>` placeholders — fill them in with your own
> keys before running, and never commit real keys.

> **Open decision:** whether APIM ships in this repo at all is tracked in the root
> [README](../../README.md) under **🔒 TO BE DETERMINED — open decisions before publish**.

