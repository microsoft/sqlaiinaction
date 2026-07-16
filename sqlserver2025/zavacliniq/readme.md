# ZavaClinIQ – AI-Powered Healthcare Demo (SQL Server 2025)

An outpatient clinical assistant demo using **SQL Server 2025** vector search, DiskANN indexing, and **Foundry Local** to generate care plans via RAG — all running locally on a laptop with no cloud dependencies.

## Architecture

```
 Symptom prompt
      │
      ▼
 ┌──────────────────────────────────────────┐
 │  SQL Server 2025                         │
 │                                          │
 │  1. VECTOR SEARCH (DiskANN, cosine)      │
 │     → top-K clinical evidence chunks     │
 │     → 3x over-fetch for post-filtering   │
 │                                          │
 │  2. PROMPT ASSEMBLY (JSON_OBJECT)        │
 │     → patient context + evidence + rules │
 │                                          │
 │  3. REST CALL (sp_invoke_external_rest   │
 │     _endpoint → Caddy HTTPS → Foundry)   │
 │                                          │
 │  4. PARSE & PERSIST (JSON → ledger)      │
 └──────────────┬───────────────────────────┘
                │ HTTPS
      ┌─────────┴─────────┐
      ▼                   ▼
 Caddy :8444         Caddy :8445
 (embeddings)        (chat)
      │                   │
      └─────────┬─────────┘
                ▼
   Foundry Local daemon :5273
   qwen3-embedding-0.6b + phi-4
```

## Setup order (first time)

Three steps, in order:

1. **Install SQL Server 2025** and confirm the service is running.
2. **Provision Foundry Local + Caddy** — `build\Setup-FoundryLocal.ps1`. This installs/starts
   the daemon + Caddy, downloads + loads both models, **imports Caddy's root CA into the Local
   Computer trust store and restarts SQL Server** so it can validate Caddy's TLS cert, then
   HTTPS sanity-checks both ports. The cert step prompts once for **UAC** (User Account Control).
3. **Deploy the database** — `build\Deploy-ZavaClinIQ.ps1`.

Steps 2 and 3 order matters: the deploy makes live HTTPS calls to Foundry while building the
database (EXTERNAL MODEL in `04`, embeddings in `05`), so Foundry must be up and the cert
trusted first.

The cert trust in step 2 self-elevates **only when the CA isn't already trusted**, so repeat
runs never prompt for UAC. It survives `Teardown-FoundryLocal.ps1`; you only re-trust if
`%APPDATA%\Caddy` is deleted (which regenerates the CA). To handle trust yourself, run setup
with `-SkipCertTrust`. Re-runs later are just `Teardown-FoundryLocal.ps1` → `Setup-FoundryLocal.ps1`.

## Prerequisites

- **SQL Server 2025** with `sp_invoke_external_rest_endpoint` enabled
- **Foundry Local CLI 0.10.1+** (public preview). Install / upgrade with winget:
  ```powershell
  winget install Microsoft.FoundryLocal
  foundry --version   # must be >= 0.10.1
  ```
  > If an older Foundry Local build shadows the new CLI, remove it and open a new
  > terminal: `Get-AppxPackage *foundry* | Where-Object Version -lt '0.10' | Remove-AppxPackage`.
- **Models** (both come from the public Foundry Local catalog):
  - **Embeddings**: `qwen3-embedding-0.6b` (1024 dims)
  - **Chat**: `phi-4` (auto-selects the best GPU variant for the machine)
- **Provision everything in one step** — `build\Setup-FoundryLocal.ps1` verifies the CLI
  version, pins the daemon port, starts the daemon, downloads + loads both models,
  smoke-tests embeddings, **installs + starts Caddy**, and runs an HTTPS sanity check
  through both Caddy ports (8444 embeddings + 8445 chat) to confirm the exact path SQL
  uses is working end-to-end:
  ```powershell
  build\Setup-FoundryLocal.ps1
  ```
  In 0.10.x a **single daemon serves both models on one port** (pinned to `5273`).
  To reset to a clean state before re-running, use the teardown script:
  ```powershell
  build\Teardown-FoundryLocal.ps1   # stops Caddy, unloads models, stops daemon, clears cache, resets port
  ```
- **Caddy HTTPS reverse proxy** — SQL Server requires HTTPS with a trusted cert, and
  Foundry Local serves plain HTTP. Caddy terminates TLS in front of the daemon. The setup
  script installs Caddy (`winget install CaddyServer.Caddy`) and starts it with
  [build/Caddyfile](build/Caddyfile); both sites proxy to the single daemon port:
  - Port 8444 → embeddings → `127.0.0.1:5273`
  - Port 8445 → chat → `127.0.0.1:5273`

  To run Caddy by hand instead: `caddy start --config build\Caddyfile --adapter caddyfile`.

  > **Windows Firewall prompt:** the first time Caddy starts it opens an HTTP/3 (UDP)
  > listener, so Windows Defender Firewall pops up "Allow Caddy to communicate on these
  > networks." Approving it is optional — SQL reaches Caddy over loopback, which the
  > firewall never blocks — but click **Allow access** to dismiss it cleanly (private
  > networks are sufficient). It requires admin approval.
- **Caddy root CA trust (automated)**: `Setup-FoundryLocal.ps1` imports
  `%APPDATA%\Caddy\pki\authorities\local\root.crt` into the Local Computer **Trusted Root
  Certification Authorities** store and restarts SQL Server so it can validate Caddy's TLS
  cert. It self-elevates with a single **UAC** prompt, and only when the CA isn't already
  trusted (repeat runs don't prompt). To do it manually instead — or if you run setup with
  `-SkipCertTrust` — import via `certlm.msc` → **Trusted Root Certification Authorities** →
  **Import** (`root.crt` above), then **restart the SQL Server service**.

## Key Design Decisions

- **Runtime model auto-detection**: The care plan proc queries `/v1/models` at runtime to discover the loaded Phi-4 variant ID. This eliminates hardcoded model names that vary per machine (CPU vs. GPU variants).
- **Post-filter compensation**: `vector_search()` in SQL Server 2025 applies JOINs and WHERE clauses *after* the ANN index scan. The vector search proc over-fetches 3x (`top_n = @TopK * 3`) and caps results with `TOP (@TopK)` to ensure enough rows survive filtering.
- **Prompt engineering for local SLMs**: The system prompt includes explicit rules — name specific drugs with doses, check allergies, include BP targets, address all abnormal vitals, and provide symptom relief. This compensates for smaller model capabilities vs. frontier models.
- **`sp_invoke_external_rest_endpoint` timeout max is 230 seconds**: Prompts are kept concise (max_tokens=1536, chunk previews capped at 500 chars) to stay within this limit.
- **Append-only ledger**: Every care plan is persisted to `care.CarePlanLedger` with full audit trail — patient context, evidence used, model version, HTTP status, and raw response. Ledger table ensures immutability.

## Setup Scripts (run in order)

All setup scripts live in [build/](build/) and build the `zavacliniq` database from
scratch. The quickest path is the deploy script, which runs the build set in order and
stops on the first error:
```
build\Deploy-ZavaClinIQ.ps1
```
To run them by hand instead: `00_prereqs.sql` and `01_database.sql` run against
**master**; everything else runs against **zavacliniq**. `-I` sets `QUOTED_IDENTIFIER ON`
(sqlcmd defaults it OFF), which the JSON CHECK constraints and `CREATE VECTOR INDEX`
require:
```
sqlcmd -S localhost -d master     -E -I -i build\00_prereqs.sql
sqlcmd -S localhost -d master     -E -I -i build\01_database.sql
sqlcmd -S localhost -d zavacliniq -E -I -i build\02_schema.sql   # ...and so on through 10
```

| # | Script | Runs against | Purpose |
|---|--------|--------------|---------|
| 00 | `build/00_prereqs.sql` | master | Enable `sp_invoke_external_rest_endpoint` via `sp_configure` |
| 01 | `build/01_database.sql` | master | Create the `zavacliniq` database; enable ADR, Optimized Locking, PREVIEW_FEATURES |
| 02 | `build/02_schema.sql` | zavacliniq | Schemas (`content`, `care`), tables, indexes, append-only ledger table, roles & grants |
| 03 | `build/03_seeddata.sql` | zavacliniq | Insert 15 clinical documents and 38 text chunks (SOPs, symptom playbooks, escalation policies, allergy cross-reference) |
| 04 | `build/04_ai_model.sql` | zavacliniq | Register `FoundryLocalEmbeddingModel` EXTERNAL MODEL (→ Caddy → Foundry Local embeddings) + fail-fast `AI_GENERATE_EMBEDDINGS` sanity check (non-null, 1024-dim) |
| 05 | `build/05_generate_embeddings.sql` | zavacliniq | Generate 1024-dim embeddings for all chunks via `AI_GENERATE_EMBEDDINGS` |
| 06 | `build/06_create_vector_index.sql` | zavacliniq | Create DiskANN vector index on embeddings (cosine metric, MAXDOP=8) |
| 07 | `build/07_create_proc_for_vector_search.sql` | zavacliniq | Create `content.SearchChunksByPrompt_Vector` — vector search with 3x over-fetch for post-filtering |
| 08 | `build/08_ai_agent_care_plan.sql` | zavacliniq | Create `care.usp_ai_agent_care_plan` — RAG agent proc (auto-detects Phi-4 variant, builds prompt, calls LLM, parses JSON, writes ledger) |
| 09 | `build/09_add_clinics.sql` | zavacliniq | Create `ref.States` lookup + `org.Clinics` (25 clinics); add 5 patients with vitals and care plans |
| 10 | `build/10_verify.sql` | zavacliniq | Read-only post-deploy gate — asserts corpus, embeddings (one per chunk), external model, vector index, both procs, and seed data; `RAISERROR` (sev 16) stops the deploy on any failure |

## Demo Scripts

After setup, use the consolidated on-stage scripts in [demo/](demo/) to demonstrate the
system live. Only these two execute live:

| Script | What it shows |
|--------|---------------|
| `demo/04_call_vector_search.sql` | Vector search for "Bad migraine, blurry vision" — returns top ranked clinical evidence chunks (~400ms) |
| `demo/06_call_ai_agent_care_plan.sql` | Full RAG pipeline end-to-end: vector search → prompt assembly → Foundry Local inference → JSON parse → ledger insert (~60-85s) |

> The other `demo/` scripts (teaching order, with slides and an SSMS Copilot prompt) are
> marked **do not execute** — they recreate objects the `build/` scripts already deployed.

### What the care plan includes

The RAG agent generates a structured JSON care plan with:
- **Assessment** — clinical reasoning grounded in the retrieved evidence
- **Contraindications** — allergy checks against the patient's known allergies
- **Medications** — specific drug names, doses, and routes (e.g. nicardipine 5 mg/h IV)
- **Follow-up** — imaging, monitoring, BP targets, specialist referrals

### Tablet UI (visual demo)

Presentation assets live in [resources/](resources/):

| File | Purpose |
|------|---------|
| `resources/tablet-demo.html` | Static HTML page — tablet interface with patient vitals and AI care plan |
| `resources/tablet-app.js` | Auto-types symptom prompt, simulates AI processing, renders hardcoded care plan |
| `resources/tablet-styles.css` | Professional healthcare UI styling |
| `resources/architecture-slide.html` | Single-edge-device architecture diagram (1280×720, 16:9) |
| `resources/architecture-slide.png` | Rendered slide (2560×1440) for full-screen PowerPoint |

> **Note:** The tablet UI uses hardcoded data for visual demo purposes. The SQL scripts (`demo/06_call_ai_agent_care_plan.sql`) run the real end-to-end RAG flow against Foundry Local.

## Demo Walkthrough (on-stage)

The consolidated, teaching-order version of the demo lives in [demo/](demo/) —
fewer files, narrated headers. Scripts marked **do not execute** recreate objects
the `build/` scripts already deployed; run only the two marked **EXECUTE LIVE**.

| Order | Asset | Run? | Beat |
|-------|-------|------|------|
| 1 | `resources/architecture-slide.png` (or `.html` full-screen) | show | Frame the story: SQL Server 2025 + Foundry Local on one edge device, no cloud, no network |
| 2 | `demo/01_clinical_evidence_building_blocks.sql` | walk through | The four building blocks — `CREATE EXTERNAL MODEL`, `VECTOR(1024)`, `AI_GENERATE_EMBEDDINGS`, `CREATE VECTOR INDEX` |
| 3 | `demo/02_security_and_prereqs.sql` | walk through | Four trust layers — server switch, HTTPS/TLS via Caddy, trusted cert, least-privilege |
| 4 | `demo/03_vector_search_proc.sql` | walk through | How `VECTOR_SEARCH()` is wrapped in a proc for plain-English questions |
| 5 | `demo/04_call_vector_search.sql` | **EXECUTE LIVE** | Ask the knowledge base a clinical question → ranked evidence chunks (~400ms) |
| 6 | `demo/05_ai_agent_care_plan_proc.sql` | walk through | The RAG agent proc — variant auto-detect, prompt assembly, chat call, JSON parse, ledger |
| 7 | `demo/06_call_ai_agent_care_plan.sql` | **EXECUTE LIVE** | Full pipeline for Art Vandelay (hypertensive emergency) → structured care plan + ledger (~60-85s) |
| 8 | `demo/ssms_copilot_prompt.md` | optional | SSMS Copilot prompt to explain/drive the flow in-editor |
| 9 | `resources/tablet-demo.html` | optional | Visual closer — clinician tablet view of vitals + AI care plan |

> **All procedures are created by `build/`, not by `demo/`.** `demo/03` and `demo/05` are
> read-only *teaching copies* of the procs `build/07` and `build/09` already deployed
> (`content.SearchChunksByPrompt_Vector` and `care.usp_ai_agent_care_plan`). They use
> `CREATE OR ALTER` with the **same object names**, so running them wouldn't create
> duplicates — it would **overwrite** the deployed procs with the reformatted/condensed
> demo variants. Only `demo/04` and `demo/06` (the two **EXECUTE LIVE** call scripts)
> are meant to run; `demo/01` and `demo/02` are narration-only.

> **Run the live scripts automatically:** `demo\Run-LiveDemo.ps1` executes just `demo/04`
> and `demo/06` in order (skips the narration/teaching copies), printing per-script timing.
> Add `-Pause` to wait for Enter before each script for on-stage pacing.

> Regenerate the slide PNG with the [html-slide-to-png](../../.github/skills/html-slide-to-png/SKILL.md) skill
> (Edge classic headless at `--window-size=1280,720 --force-device-scale-factor=2`).

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `sp_invoke_external_rest_endpoint` returns certificate error | Caddy root CA not trusted by SQL Server | Re-run `build\Setup-FoundryLocal.ps1` (auto-imports the CA + restarts SQL via one UAC prompt), or import `%APPDATA%\Caddy\pki\authorities\local\root.crt` via `certlm.msc` and restart SQL Server |
| Model returns 400 for `phi-4` | API requires variant-specific ID, not catalog alias | Proc auto-detects via `/v1/models` — ensure phi-4 is loaded: `foundry model load phi-4` |
| Care plan times out (>230s) | Prompt too large or max_tokens too high | Reduce chunk preview length, lower max_tokens, simplify system prompt |
| Vector search returns fewer rows than expected | Post-filtering removes rows after ANN scan | Already handled: proc over-fetches 3x and caps with `TOP (@TopK)` |
| Embedding generation fails | Caddy not running or embedding model not loaded | Re-run `build\Setup-FoundryLocal.ps1` (starts Caddy + loads both models), or manually `foundry model load qwen3-embedding-0.6b` |
| `Phi-4` not found in `/v1/models` | Model not loaded into Foundry service | Run `foundry model load phi-4` |
