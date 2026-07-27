# Presenter Runbook — ZavaFin Act 3: Narrative Search + AI Loan Scoring

> **For Anna (or anyone presenting).** What to *do*, what to *type*, and what to *say* —
> step by step. The deep operator notes are in [README.md](README.md); build/provision lives
> in [../build/README.md](../build/README.md).
>
> **What this demo proves:** Azure SQL **Hyperscale** does semantic vector search *and*
> in-database Phi-4 loan scoring **natively in T-SQL** — no data leaves the database — and the
> same scoring engine can be driven by a Foundry agent through DAB/MCP.
>
> **Ask Copilot** `walk me through the hyperscale demo` and the `demo-runbook` skill will pace
> you through the steps below. Build/provision is owned by the `hyperscaleai` skill.

---

## Before you start (setup)

The demo runs **already-deployed objects**. If the DB isn't built yet, ask Copilot
`build the hyperscale demo` (invokes the `hyperscaleai` skill: `basedeploy` → SQL `00`–`04`).

Then, before presenting:
- Run `az login` (the runner uses Entra `ActiveDirectoryDefault` — reuses your token).
- Confirm **go-sqlcmd** is installed (`winget install sqlcmd`) — the classic ODBC `sqlcmd`
  can't do Entra `--authentication-method`.
- The pending demo application is **ApplicationId 1** (Art Vandelay, SmallBusiness $150k).

## Reset between runs

Step 1 (`00-reset.sql`) *is* the reset — it clears rows from prior runs and sets ApplicationId 1
back to Pending. Just re-run the demo from the top. To reset by hand:

```powershell
$demo = 'c:\sqlaiinaction\hyperscale\demo'
sqlcmd -S zavafinsqlserver.database.windows.net -d zavalending --authentication-method=ActiveDirectoryDefault -N -I -b -i "$demo\sql\00-reset.sql"
```

---

## The walkthrough

Drive all four steps with the runner. `-Pause` waits for **Enter** before each step so you
control pacing on stage; `-ReplicaDatabase` sends the vector read to the optional named replica.

```powershell
cd c:\sqlaiinaction\hyperscale\demo
./Run-LiveDemo.ps1 -ReplicaDatabase zavalending_NamedReplica -Pause
```

### Step 1 — Reset · primary · [sql/00-reset.sql](sql/00-reset.sql)
- **Do:** press Enter to run the reset.
- **Say:** *"Clean slate — I'm clearing any rows from earlier runs so we start from a known state."*
- **Audience sees:** demo state reset (rows >100 cleared, ApplicationId 1 → Pending).

### Step 2 — Narrative Search · named replica (or primary) · [sql/03-vector-search-replica.sql](sql/03-vector-search-replica.sql)
- **Do:** press Enter. This runs `usp_HybridLoanSearch` — a plain-English prompt becomes an
  embedding and returns the most semantically similar loans.
- **Say:** *"No keywords. I describe the kind of loan in plain English, and DiskANN vector search
  finds the closest historical narratives — running on a read-isolated named replica."*
- **Audience sees:** ranked similar loans by semantic distance.

### Step 3 — DML on a vector-indexed table · primary · [sql/04-dml-insert-search.sql](sql/04-dml-insert-search.sql)
- **Do:** press Enter. Inserts three new loans, generates their embeddings, and searches again.
- **Say:** *"I just inserted three brand-new loans. Their embeddings are generated inline and
  they're immediately searchable — no index rebuild. This is a V3 updateable DiskANN index."*
- **Audience sees:** the newly inserted loans appear in search results.

### Step 4 — AI Loan Scoring · primary · [sql/07-execute-scoring.sql](sql/07-execute-scoring.sql)
- **Do:** press Enter. Runs `usp_ScoreLoanApplication` for ApplicationId 1.
- **While it runs (up to ~2 min):** narrate the flow — vector search finds similar historical
  loans → Phi-4 writes a risk narrative → the decision is written to a tamper-evident ledger with
  a HASHBYTES audit hash. All in T-SQL, all inside the database.
- **Say:** *"Vector search, an LLM risk assessment, and an auditable decision — one stored
  procedure, zero data leaving the database boundary."*
- **Audience sees:** a scored decision plus the Phi-4 risk narrative, written to `LoanDecisionAudit`.

---

## Part 2 (optional) — same engine, driven by a Foundry agent

Exposes `usp_ScoreLoanApplication` as an MCP tool via DAB and drives it from a Foundry agent —
"one engine, two surfaces." Deploy per [../build/loan-scoring-agent/](../build/loan-scoring-agent/),
wire up per [loan-scoring-agent/foundry-agent-setup.md](loan-scoring-agent/foundry-agent-setup.md),
then in the agent chat type these literal prompts:

```
Show me all pending loan applications
```
```
Score loan application #1
```
```
What was the decision?
```

- **Say:** *"The agent never writes SQL. RBAC limits it to read + execute — the vector search,
  the Phi-4 call, and the audit hash all stay in the database."*

---

## If it breaks
- **`Msg 31629 … exceeded the timeout value` on Step 4:** almost always Phi-4 deployment capacity
  too low — deploy Phi-4 at `--sku-capacity 50`+ (GlobalStandard). A cold start or killed terminal
  can also cause it — just re-run.
- **`Msg 42274` on vector search:** the V3 index rejects legacy `VECTOR_SEARCH(... TOP_N=…)`.
  The demo uses `TOP (N) WITH APPROXIMATE` — make sure you're on the deployed scripts.
- **Entra auth failure:** run `az login`; you must be the server's Entra admin
  (`Provision-Hyperscale.ps1` sets that). Don't pass both `-G` and `--authentication-method`.
- **No named replica:** drop `-ReplicaDatabase` — Step 2 runs on the primary with identical results.

## Quick reference
| Fact | Value |
|---|---|
| Server / DB | `zavafinsqlserver.database.windows.net` · `zavalending` |
| Named replica | `zavalending_NamedReplica` (optional) |
| Embeddings | `text-embedding-3-large` (3072-dim) via `AI_GENERATE_EMBEDDINGS` |
| Chat / scoring | `Phi-4` via `sp_invoke_external_rest_endpoint` |
| Pending app | **ApplicationId 1** — Art Vandelay, SmallBusiness $150k |
| Audit | `LoanDecisionAudit` ledger (`APPEND_ONLY = ON`) + HASHBYTES |
| Skills | `hyperscaleai` (build/run) · `demo-runbook` (presenter guide) |
