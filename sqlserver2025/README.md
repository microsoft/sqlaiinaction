# SQL Server 2025 — Edge & On-the-Ground AI Demos

Part of the **SQL and AI for Developers in Action** keynote. This folder holds two
self-contained clinical-AI demos that run **where the data lives** — vector search,
DiskANN indexing, and RAG (retrieval-augmented generation) executing **inside SQL Server
2025**, with model serving on the laptop or on-prem GPU. No cloud API calls for
inference; patient data never leaves the machine or the network.

Both demos use the same SQL Server 2025 building blocks:

- **`VECTOR(1024)`** columns + **DiskANN vector index** (cosine metric)
- **`VECTOR_SEARCH()`** ANN retrieval with 3× over-fetch to survive post-filtering
- **`sp_invoke_external_rest_endpoint`** to call a local/on-prem chat model
- **Append-only ledger** tables for immutable clinical audit trails
- **Accelerated Database Recovery** + **Optimized Locking**

## The two demos

| | [zavacliniq/](zavacliniq/) — **ZavaClinIQ** | [zavahospital/](zavahospital/) — **ZavaHospital** |
|---|---|---|
| **Setting** | Outpatient clinic | Inpatient hospital |
| **Runs on** | A single laptop | On-prem / edge GPU cluster |
| **Model serving** | [Foundry Local](https://learn.microsoft.com/azure/ai-foundry/foundry-local/) (Windows, DirectML/WinML) | [NVIDIA NIM](https://www.nvidia.com/en-us/ai-data-science/products/nim-microservices/) on AKS (T4 GPUs) |
| **Embeddings** | `qwen3-embedding-0.6b` (1024d) | `nvidia/nv-embedqa-e5-v5-query` (1024d) |
| **Chat model** | `phi-4` (auto-detects best GPU variant) | `meta/llama-3.2-3b-instruct` |
| **Embedding call** | `EXTERNAL MODEL` → Caddy HTTPS → Foundry | `AI_GENERATE_EMBEDDINGS ... USE MODEL` → NIM |
| **TLS layer** | Caddy reverse proxy (ports 8444/8445) | AKS ingress, self-signed cert |
| **Scale** | 15 documents / 38 chunks, 5 patients | 5,000 patients, ~2,600 doctor notes, ~15k vitals |
| **Extra SQL 2025 features** | JSON prompt assembly, runtime model auto-detection | Row-Level Security, encounter-narrative embeddings |
| **What it shows** | Full local RAG care-plan generation | Similar-case retrieval + RAG across a large corpus |

## Where to start

Each demo is independent — pick one and follow its own `readme.md`.

### ZavaClinIQ (fully local, laptop)

1. Stand up **Foundry Local** + Caddy and import the root CA (see prerequisites).
2. Run the numbered setup scripts in [zavacliniq/build/](zavacliniq/build/)
   (`00_prereqs.sql` → `09_add_clinics.sql`).
3. Demo with `demo/04_call_vector_search.sql` (retrieval) and
   `demo/06_call_ai_agent_care_plan.sql` (end-to-end RAG), the consolidated on-stage set in
   [zavacliniq/demo/](zavacliniq/demo/), or the tablet UI (`tablet-demo.html`).

→ [zavacliniq/readme.md](zavacliniq/readme.md) · execution order in the [zavacliniq skill](../.github/skills/zavacliniq/SKILL.md)

### ZavaHospital (on-prem GPU)

1. **Stand up NVIDIA NIM on AKS first** — required before any SQL runs.
2. Deploy the database from the numbered scripts in [zavahospital/build/](zavahospital/build/).
3. Present from the clean walkthrough scripts in [zavahospital/demo/](zavahospital/demo/),
   or stand up the Digital Chart / Clinical Search UIs.

→ [zavahospital/readme.md](zavahospital/readme.md) · execution order in the [zavahospital skill](../.github/skills/zavahospital/SKILL.md) · [zavahospital/build/nvidianim/](zavahospital/build/nvidianim/) (deploy this first)

## Common prerequisites (both demos)

Everything below is shared by ZavaClinIQ and ZavaHospital. Each demo's `readme.md`
adds its own model-serving specifics (Foundry Local vs. NIM on AKS).

- **SQL Server 2025** (evaluation or later) with the vector engine and DiskANN
  available out of the box.
- **`sp_invoke_external_rest_endpoint` enabled** — turned on via `sp_configure`
  (`00_prereqs.sql` in each demo).
- **A T-SQL client** to run the numbered scripts — [`sqlcmd`](https://learn.microsoft.com/sql/tools/sqlcmd/sqlcmd-utility),
  SSMS, or the VS Code **MSSQL** extension.
- **A model-serving layer reachable over HTTPS**, exposing:
  - an **embeddings** endpoint that returns **1024-dim** vectors, and
  - a **chat/completions** endpoint.
  (ZavaClinIQ uses Foundry Local behind a Caddy proxy; ZavaHospital uses NVIDIA NIM
  on AKS.)
- **TLS trust** — the serving layer's root/self-signed certificate imported into the
  SQL Server host trust store, **then restart the SQL Server service** so it picks up
  the new trust. Without this, `sp_invoke_external_rest_endpoint` fails with a
  certificate error.
- **Hostname/DNS resolution** from the SQL host to the serving endpoint (Caddy ports
  `8444`/`8445` for ZavaClinIQ; `nim-aks.local` in the hosts file for ZavaHospital).
- **A database master key** where the demo creates external-endpoint credentials
  (see each demo's setup scripts).

See each demo's `readme.md` for exact model IDs, ports, placeholders, and
troubleshooting.
