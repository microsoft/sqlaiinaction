# `demo/sql/` — live demo steps

The T-SQL run **on stage** by [`../Run-LiveDemo.ps1`](../Run-LiveDemo.ps1) (or by hand). These
scripts only **execute** objects that [`../../build/`](../../build/) already deployed — they
don't create anything.

| Step | Script | Connect to | Shows |
|------|--------|-----------|-------|
| 1 | `00-reset.sql` | **primary** | Reset demo state (clears rows > 100, resets `ApplicationId 1` to Pending). |
| 2 | `03-vector-search-replica.sql` | **named replica** (`zavalending_NamedReplica`), or primary | **Narrative Search** — `usp_HybridLoanSearch` ranks semantically similar loans. |
| 3 | `04-dml-insert-search.sql` | **primary** | **DML on a vector-indexed table** — insert 3 loans, instantly searchable, no rebuild. |
| 4 | `07-execute-scoring.sql` | **primary** | **AI Loan Scoring** — `usp_ScoreLoanApplication` → Phi-4 → auditable decision. |

`Run-LiveDemo.ps1` runs `00-reset` first every time, so each run self-resets. See
[`../README.md`](../README.md) for the runner's flags and auth (Entra by default via `az login`).
