# basedeploy — base schema + seed for the Act 3 demo

The Act 3 demo (Narrative Search + AI Loan Scoring) runs on top of `ZavaLendingDB`. In the
original story that database arrived via the **Act 1 (Migrate)** path; this folder makes the
demo **self-contained** — it provisions a small Hyperscale database and loads the same base
schema + seed data the AI objects expect. Everything here uses `az` + `sqlcmd` (no `sqlsim`).

> **Requires [go-sqlcmd](https://learn.microsoft.com/sql/tools/sqlcmd/sqlcmd-utility)**
> (`winget install sqlcmd`) for the Entra `--authentication-method` flag — the classic ODBC
> `sqlcmd` doesn't support it. The runners auto-detect the go-sqlcmd binary.

## What's here

| File | Purpose |
|------|---------|
| [`Provision-Hyperscale.ps1`](Provision-Hyperscale.ps1) | Create the Azure SQL **Hyperscale** server + database (and optionally an Analytics named replica). Idempotent. |
| [`01-setup-zava-lending-db.sql`](01-setup-zava-lending-db.sql) | Base schema + seed: `Applicants`, `LoanHistory`, `LoanApplications`, `LoanDecisions` + the `LoanDecisionAudit` ledger; 1,000 applicants, 1,000 loans (100 curated + 900 generated), and the pending Vandelay application (`ApplicationId 1`). Idempotent (drops + recreates). |
| [`Deploy-Base.ps1`](Deploy-Base.ps1) | Runs `01-setup-zava-lending-db.sql` via `sqlcmd`. |
| [`Teardown-Hyperscale.ps1`](Teardown-Hyperscale.ps1) | Delete the database / named replica (and optionally the server or resource group). Confirmation-gated. |

## Run order — from nothing to a demo-ready database

```powershell
# 1. Provision the Hyperscale server + database (prompts for a new SQL admin password)
./Provision-Hyperscale.ps1 -ResourceGroup zavafinrg -Server zavafinsqlserver
#    add -CreateNamedReplica for the optional Analytics replica used by demo Part 1 step 2

# 2. Load the base schema + seed data
./Deploy-Base.ps1 -Server zavafinsqlserver.database.windows.net -Database zavalending

# 3. Deploy the AI objects (parent folder), in order — see ../README.md
sqlcmd -S zavafinsqlserver.database.windows.net -d zavalending --authentication-method=ActiveDirectoryDefault -N -I -i ..\00-add-loan-narratives.sql
sqlcmd -S zavafinsqlserver.database.windows.net -d zavalending --authentication-method=ActiveDirectoryDefault -N -I -i ..\01-embeddings-setup.sql
sqlcmd -S zavafinsqlserver.database.windows.net -d zavalending --authentication-method=ActiveDirectoryDefault -N -I -i ..\02-vector-index.sql
sqlcmd -S zavafinsqlserver.database.windows.net -d zavalending --authentication-method=ActiveDirectoryDefault -N -I -i ..\03-hybrid-search-procedure.sql
sqlcmd -S zavafinsqlserver.database.windows.net -d zavalending --authentication-method=ActiveDirectoryDefault -N -I -i ..\04-loan-scoring.sql
```

Both PowerShell scripts authenticate with **Microsoft Entra ID by default** (reusing your
`az login`). Use `-AuthMethod SqlPassword -SqlUser <login>` for classic SQL auth, or
`-AuthMethod ActiveDirectoryInteractive` for a browser sign-in.

## Before step 3 — what you must supply

The AI scripts in the parent [../](../) folder call Azure AI and are **not** runnable
unedited:

- **An Azure AI resource** (Azure OpenAI / AI Services) with two deployments:
  `text-embedding-3-large` (embeddings) and `Phi-4` (scoring). Nothing here provisions it.
- **Fill in the placeholders** in [../01-embeddings-setup.sql](../01-embeddings-setup.sql):
  the master-key password, the credential `api-key`, and the endpoint URL (the same endpoint
  is also referenced in [../04-loan-scoring.sql](../04-loan-scoring.sql)).

## Teardown

```powershell
# Delete the named replica + database (leaves the server)
./Teardown-Hyperscale.ps1 -ResourceGroup zavafinrg -Server zavafinsql

# Or remove everything
./Teardown-Hyperscale.ps1 -ResourceGroup zavafinrg -Server zavafinsql -RemoveResourceGroup
```

> The base data is small (~1,000 rows) on purpose — Act 3 searches ~100 richly-written loan
> narratives, so it works on any service tier. The large-scale (500K–12M row) columnstore
> build is a separate Act 2 concern and is intentionally **not** included here.
