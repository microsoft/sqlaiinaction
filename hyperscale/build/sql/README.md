# `build/sql/` — Act 3 AI deploy scripts

The numbered T-SQL that adds **Narrative Search** and **AI Loan Scoring** on top of an
existing `ZavaLendingDB`. Run in order against the **primary** database.

**Prerequisite:** the base schema + seed must already exist — deploy it first from
[`basedeploy/`](basedeploy/) (`Provision-Hyperscale.ps1` → `Deploy-Base.ps1`), or from a prior
migration. Fill the placeholder secrets in `01-embeddings-setup.sql` before running. See the
full prerequisite list in [`../README.md`](../README.md).

**Tooling:** [go-sqlcmd](https://learn.microsoft.com/sql/tools/sqlcmd/sqlcmd-utility)
(`winget install sqlcmd`) — the classic ODBC `sqlcmd` can't do the Entra
`--authentication-method` flag these scripts use.

| Step | Script | Creates |
|------|--------|---------|
| 0 | `00-add-loan-narratives.sql` | `LoanHistory.LoanNarrative` column + text (rows 1–100) + full-text catalog/index — the bridge step Narrative Search embeds. |
| 1 | `01-embeddings-setup.sql` | Master key, DB-scoped credential, `CREATE EXTERNAL MODEL` (embeddings), `LoanNarrativeEmbeddings` table, and the embeddings via `AI_GENERATE_EMBEDDINGS`. |
| 2 | `02-vector-index.sql` | The DiskANN `CREATE VECTOR INDEX` on the embedding column. |
| 3 | `03-hybrid-search-procedure.sql` | `usp_HybridLoanSearch` — semantic search with `TOP (N) WITH APPROXIMATE`. Powers **Narrative Search**. |
| 4 | `04-loan-scoring.sql` | `LoanDecisionAudit` ledger + `usp_ScoreLoanApplication` — vector search + Phi-4 scoring via `sp_invoke_external_rest_endpoint`. Powers **AI Loan Scoring**. |

Run each with, e.g.:

```powershell
sqlcmd -S zavafinsqlserver.database.windows.net -d zavalending `
  --authentication-method=ActiveDirectoryDefault -N -I -i 00-add-loan-narratives.sql
```

Subfolder: [`basedeploy/`](basedeploy/) — provision the Hyperscale DB + load the base
schema/seed (run **before** the scripts above).
