# Demo 3 — "The Engine Knows: Vector Search + AI Scoring"

> **Session:** SQL and AI for Developers in Action — VS Live keynote  
> **Estimated time:** ~3.5 minutes  
> **Presenter:** Bob Ward (driving) · Priya Sathy (narrating) · Anna Hoffman (assisting)  
> **Prerequisite:** Demo 2 (Hyperscale infrastructure + named replicas must already be shown)

---

## What This Demo Proves

The ZavaLendingDB database from Demo 2 isn't just big and fast — it's **intelligent**. Native vector search in T-SQL finds similar historical loans, Azure OpenAI scores the risk, and every decision is auditable. The key architectural insight: **vector search runs on the Analytics named replica**, not the primary. The primary handles writes and AI scoring. Clean workload separation — no contention.

---

## Architecture

```
  ┌─────────────────────────────────────┐
  │         App Tier / Demo SSMS        │
  │                                     │
  │   ① Query Analytics replica         │
  │   ② Get similar loans as JSON       │
  │   ③ Pass JSON to primary            │
  │   ④ Primary calls OpenAI + writes   │
  └──────────┬──────────────┬───────────┘
             │              │
    ┌────────▼────────┐  ┌──▼──────────────────┐
    │ ANALYTICS       │  │ PRIMARY              │
    │ Named Replica   │  │ ZavaLendingDB        │
    │ 80 vCores       │  │ 192 vCores           │
    │                 │  │                      │
    │ VECTOR_DISTANCE │  │ sp_invoke_external_  │
    │ over 12M loans  │  │ rest_endpoint        │
    │ DiskANN index   │  │ → Azure OpenAI       │
    │                 │  │ → INSERT decision    │
    │ Returns JSON    │  │ → HASHBYTES audit    │
    └─────────────────┘  └──────────────────────┘
```

---

## Demo Flow

> Scripts run in order via [`scripts/run-demo3.ps1`](scripts/run-demo3.ps1) (01→09). The
> setup-heavy scripts — **02** (embedding generation, ~20 min) and **03** (DiskANN index
> build) — are pre-staged before the keynote, so they show as already-built on stage. The
> live on-stage beats are **01, 05, 07, and 09**; the rest are shown or skipped as time allows.

### Step 1 — Full-text search falls short (~0.5 min)
**Script:** [`scripts/01-fulltext-search-limitations.sql`](scripts/01-fulltext-search-limitations.sql) · **Primary**

- Run a keyword full-text search for a natural-language loan scenario
- Show it miss the semantically-similar loans that don't share keywords
- Sets up *why* vector search is needed

**Priya:** *"Full-text search matches words. But 'borrower with unstable income and thin credit file' isn't a keyword — it's a meaning."*

### Step 2 — Embeddings + DiskANN index (pre-staged)
**Scripts:** [`scripts/02-embeddings-setup.sql`](scripts/02-embeddings-setup.sql) → [`scripts/03-vector-index-setup.sql`](scripts/03-vector-index-setup.sql) · **Primary**

- `CREATE EXTERNAL MODEL` + `AI_GENERATE_EMBEDDINGS` populate the `vector(1536)` column
- `CREATE VECTOR INDEX` builds the DiskANN cosine index over the loan corpus
- Both run before the session (02 takes ~20 min); shown as already-built on stage

### Step 3 — Hybrid vector search (~0.5 min)
**Script:** [`scripts/04-hybrid-search-procedure.sql`](scripts/04-hybrid-search-procedure.sql) · **Primary**

- `VECTOR_SEARCH` (DiskANN, cosine) finds the most similar historical loans
- Iterative post-filtering: relational `WHERE` + vector search in one pass
- Results packaged as JSON with `FOR JSON PATH`

### Step 4 — FTS vs vector, side by side (~0.5 min)
**Script:** [`scripts/05-fts-vs-vector.sql`](scripts/05-fts-vs-vector.sql) · **Primary**

- Same natural-language query through both paths
- FTS returns keyword noise; vector returns semantically-similar loans
- Emits an HTML comparison ([`05-fts-vs-vector.html`](scripts/05-fts-vs-vector.html))

**Priya:** *"Same query — completely different answers. Full-text matches words; vector matches meaning."*

### Step 5 — Legacy vs approximate (optional)
**Script:** [`scripts/06-legacy-vs-approximate.sql`](scripts/06-legacy-vs-approximate.sql) · **Primary**

- Exact CTE-based nearest-neighbor vs `WITH APPROXIMATE` DiskANN
- Shows the latency win of approximate search at scale ([`06-legacy-vs-approximate.html`](scripts/06-legacy-vs-approximate.html))

### Step 6 — Vector search on the named replica (~1 min)
**Script:** [`scripts/07-vector-search-named-replica.sql`](scripts/07-vector-search-named-replica.sql) · **Analytics named replica**

Bob switches to a second window connected to the Analytics named replica.

- Run `VECTOR_SEARCH` over 12M historical loans on the replica's 80 dedicated vCores
- The primary handles writes and scoring; the replica handles retrieval — no contention

**Priya:** *"Vector search over 12 million loans on the Analytics replica. 80 dedicated vCores. The primary doesn't even know this is happening."*

### Step 7 — DML on vector-indexed tables (optional)
**Script:** [`scripts/08-vector-dml-new-data.sql`](scripts/08-vector-dml-new-data.sql) · **Primary**

- Insert/update loans on a DiskANN-indexed table
- Show the index stays queryable as new data lands

### Step 8 — AI loan scoring on the primary (~1 min)
**Script:** [`scripts/09-ai-loan-scoring.sql`](scripts/09-ai-loan-scoring.sql) · **Primary**

- Take the similar loans (as JSON) and score the pending application
- `sp_invoke_external_rest_endpoint` calls Azure OpenAI for a risk narrative referencing those loans
- Decision stored with full audit trail + `HASHBYTES` tamper detection

**Priya:** *"Vector search on the replica, decisioning on the primary. Every decision explainable, every decision auditable."*

---

## Files

| # | File | Purpose | Runs On |
|---|------|---------|---------|
| 01 | `scripts/01-fulltext-search-limitations.sql` | FTS keyword vs natural language | Primary |
| 02 | `scripts/02-embeddings-setup.sql` | External model + embedding generation (~20 min) | Primary |
| 03 | `scripts/03-vector-index-setup.sql` | DiskANN vector index + quick test | Primary |
| 04 | `scripts/04-hybrid-search-procedure.sql` | Hybrid search procs (VECTOR_SEARCH) | Primary |
| 05 | `scripts/05-fts-vs-vector.sql` | FTS vs Vector Search comparison + HTML | Primary |
| 06 | `scripts/06-legacy-vs-approximate.sql` | Legacy CTE vs WITH APPROXIMATE + HTML | Primary |
| 07 | `scripts/07-vector-search-named-replica.sql` | Vector search on named replica | Named Replica |
| 08 | `scripts/08-vector-dml-new-data.sql` | DML on vector-indexed tables | Primary |
| 09 | `scripts/09-ai-loan-scoring.sql` | AI loan scoring with Phi-4 | Primary |
| — | `scripts/run-demo3.ps1` | Automated runner for all scripts | N/A |
| — | `copilot-prompts/demo3-prompts.md` | Copilot prompts for live coding | N/A |

---

## Key Announcements Demonstrated

| Feature | How It Appears |
|---------|---------------|
| **Native VECTOR_DISTANCE** | `VECTOR_DISTANCE('cosine', @embedding, lh.ApplicationEmbedding)` in T-SQL |
| **VECTOR(1536) data type** | Embedding column on LoanHistory table |
| **DiskANN vector index** | Indexed vector search over millions of rows |
| **Iterative post-filtering** | WHERE clause filters + vector search in one pass |
| **sp_invoke_external_rest_endpoint** | Direct Azure OpenAI call from T-SQL |
| **OPENJSON** | Parse replica results on the primary |
| **HASHBYTES** | SHA2_256 tamper detection on AI decisions |
| **Named replica workload isolation** | Vector search on Analytics replica, writes on primary |

---

## Pre-Demo Checklist

- [ ] ZavaLendingDB setup complete (Demo 2: `01-setup-zava-lending-db.sql`)
- [ ] Named replicas created: Analytics (80 vCores) + Reporting (40 vCores)
- [ ] Azure OpenAI credential configured (database-scoped credential `AzureOpenAI`)
- [ ] LoanHistory populated with 50K+ rows and pre-computed embeddings
- [ ] DiskANN vector index built on `LoanHistory.ApplicationEmbedding`
- [ ] Pending application exists (ApplicationId for demo)
- [ ] Two SSMS windows: one for primary, one for Analytics replica
- [ ] Network access to Azure OpenAI endpoint verified

---

## Dependency on Demo 2

This demo uses the ZavaLendingDB database and named replicas set up in **Demo 2 (The Destination)**. The database schema, sample data, and named replica infrastructure must already exist. Demo 2 shows *why* Hyperscale; Demo 3 shows *what runs on it*.
