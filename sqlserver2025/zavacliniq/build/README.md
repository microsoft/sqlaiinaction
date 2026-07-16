# build/ — ZavaClinIQ deployment

Everything needed to provision the local AI backend (Foundry Local + Caddy) and
deploy the `zavacliniq` database. Run this before presenting the [demo/](../demo/).

## Provisioning scripts

| Item | What it is |
|------|-----------|
| `Setup-FoundryLocal.ps1` | Installs/starts the Foundry Local daemon + Caddy, downloads + loads both models (`qwen3-embedding-0.6b`, `phi-4`), trusts Caddy's root CA + restarts SQL, and HTTPS sanity-checks both ports |
| `Teardown-FoundryLocal.ps1` | Stops Caddy + the Foundry daemon and unloads models for a clean reset |
| `Caddyfile` | Caddy reverse-proxy config — HTTPS `:8444` → embeddings, `:8445` → chat, to the Foundry daemon on `:5273` |
| `Deploy-ZavaClinIQ.ps1` | One-shot deployer — runs the numbered `00` → `10` scripts in order via `sqlcmd` (stops on first error) |

Order: `Setup-FoundryLocal.ps1` → `Deploy-ZavaClinIQ.ps1` (the deploy makes live
HTTPS calls to Foundry while building the DB, so Foundry must be up and trusted first).

## Numbered build scripts

Scripts `00`–`01` run against `master`; the rest run against `zavacliniq`.

| # | Script | Purpose |
|---|--------|---------|
| 00 | `00_prereqs.sql` | Enable `external rest endpoint` (master) |
| 01 | `01_database.sql` | Create the database + db-scoped config (ADR, optimized locking, PREVIEW_FEATURES) |
| 02 | `02_schema.sql` | Schemas (`content`, `care`), tables, indexes, append-only ledger, roles & grants |
| 03 | `03_seeddata.sql` | 15 clinical documents + 38 text chunks (SOPs, symptom playbooks, escalation policies) |
| 04 | `04_ai_model.sql` | Register `FoundryLocalEmbeddingModel` EXTERNAL MODEL + fail-fast 1024-dim sanity check |
| 05 | `05_generate_embeddings.sql` | Generate 1024-dim embeddings for all chunks via `AI_GENERATE_EMBEDDINGS` |
| 06 | `06_create_vector_index.sql` | DiskANN vector index (cosine, MAXDOP=8) |
| 07 | `07_create_proc_for_vector_search.sql` | `content.SearchChunksByPrompt_Vector` — vector search, 3x over-fetch |
| 08 | `08_ai_agent_care_plan.sql` | `care.usp_ai_agent_care_plan` — RAG agent proc (Phi-4, JSON parse, ledger write) |
| 09 | `09_add_clinics.sql` | `ref.States` + `org.Clinics` (25 clinics); 5 patients with vitals and care plans |
| 10 | `10_verify.sql` | Read-only gate — asserts corpus, embeddings, model, index, procs; `RAISERROR` on failure |
