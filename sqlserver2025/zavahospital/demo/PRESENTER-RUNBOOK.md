# Presenter Runbook — ZavaHospital (inpatient, on-prem GPU)

> **For Anna (or anyone presenting).** What to *do*, what to *type*, and what to *say* —
> script by script. The script index is in [README.md](README.md); the clinician-language
> Copilot prompt is in [ssms_copilot_prompt.md](ssms_copilot_prompt.md).
>
> **What this demo proves:** an inpatient clinical assistant that retrieves similar historical
> cases and generates a grounded recommendation, using **NVIDIA NIM on AKS** for GPU-accelerated
> serving — patient data **stays inside the network**.
>
> **Ask Copilot** `walk me through the zavahospital demo` and the `demo-runbook` skill will pace
> you through the scripts below. Build/deploy is owned by the `zavahospital` skill.

> The `demo/` folder is a **teaching-ordered view of what `build/` already deployed** — not a
> second deployment. Present all scripts in order; **only 03 and 05 execute.**
>
> **In SSMS, set the database dropdown to `zavahospital` before running anything** — the demo
> scripts carry no `USE zavahospital;`.

---

## Before you start (setup)

**NIM on AKS must be standing up before any SQL.** If the environment isn't up, ask Copilot
`deploy zavahospital` / `build the zavahospital demo` (invokes the `zavahospital` skill):
- Stand up `build/nvidianim/` (AKS cluster `aks-nvidianim`, GPU nodes, NGINX ingress, TLS) — see its README.
- Run `build/sql/` scripts `00`–`14` to deploy the `zavahospital` database.

Before presenting, confirm:
- `nim-aks.local` resolves to the AKS ingress IP (Windows hosts file) and SQL trusts the TLS cert.
- Script 03 makes a live `llama-3.2-3b` chat call through the NIM ingress — the pods must be warm.

## Reset between runs

No separate reset — the live scripts only `EXEC` deployed procs (read-only retrieval + a chat
call). Just re-run from the top. To rebuild the database, re-run the `build/sql/` scripts.

---

## The walkthrough

Two execute live (03, 05); the rest you narrate. To drive just the live ones with stage pacing:

```powershell
cd c:\sqlaiinaction\sqlserver2025\zavahospital\demo
./Run-LiveDemo.ps1 -Pause   # waits for Enter before 03 and 05
```

### 01 — Clinical recommendation building blocks · **narrate only** · [01_clinical_recommendation_building_blocks.sql](01_clinical_recommendation_building_blocks.sql)
- **Do:** narrate the four building blocks (EXTERNAL MODEL, `VECTOR`, embeddings, DiskANN index). **Do not execute.**
- **Say:** *"The AI primitives live inside SQL Server 2025 — the model is served on our own GPUs, on-prem."*

### 02 — Clinical recommendation proc · **narrate only** · [02_clinical_recommendation_proc.sql](02_clinical_recommendation_proc.sql)
- **Do:** walk the RAG proc body — vector search → gather vitals/symptoms/allergies/orders → NIM chat → structured JSON. **Do not execute** (running it overwrites the deployed proc).
- **Say:** *"Retrieval, then generation — grounded in this patient's live clinical context."*

### 03 — Run the clinical recommendation · **EXECUTE LIVE** · [03_call_clinical_recommendation.sql](03_call_clinical_recommendation.sql)
- **Do:** execute. Runs `clinical.usp_clinical_recommendation` for a random inpatient.
- **While it runs:** narrate — vector search finds similar historical encounters, the proc gathers
  the patient's vitals/symptoms/allergies/orders, and `llama-3.2-3b` on our AKS GPUs returns a
  structured recommendation. Patient data never left the network.
- **Say:** *"A grounded inpatient recommendation, generated on GPUs we control — the PHI stayed inside our walls."*
- **Audience sees:** a structured JSON recommendation.

### 04 — Doctor-notes vector search · **narrate only** · [04_doctor_notes_vector_search.sql](04_doctor_notes_vector_search.sql)
- **Do:** narrate note embedding + search (teaching copy of build `11`–`13`). **Do not execute** (overwrites the index).
- **Say:** *"Free-text doctor notes become searchable by meaning — not just keywords."*

### 05 — Run doctor-notes search · **EXECUTE LIVE** · [05_call_search_doctor_notes.sql](05_call_search_doctor_notes.sql)
- **Do:** execute. Runs the vector search over `clinical.DoctorNotes`.
- **Say:** *"I describe a clinical situation in plain English and get the most semantically similar
  notes across the ward — even when the words don't match."*
- **Audience sees:** ranked doctor notes with patient/encounter context.

---

## Closer — ask it in plain clinician language (SSMS Copilot)

With the `zavahospital` database in context, open SSMS GitHub Copilot Chat and paste (from
[ssms_copilot_prompt.md](ssms_copilot_prompt.md)):

```
In the zavahospital database, I want to find doctor notes that describe something similar to
"patient dehydrated with IV fluids and abnormal vitals" — even if the notes don't use those
exact words. The notes are in clinical.DoctorNotes (NoteText column). Show me the top 50 most
similar notes with the patient and encounter info.
```

- **Say:** *"Same semantic search, no jargon — a clinician just asks in plain language."*

---

## If it breaks
- **Script 03 times out:** `sp_invoke_external_rest_endpoint` caps at 120 s. Confirm the NIM pods
  are warm and `nim-aks.local` resolves. The chat model is small (llama-3.2-3b) — quality depends on
  the grounding facts baked into the system prompt.
- **NIM rejects the request / Content-Type error:** NIM rejects `application/json;charset=utf-8` —
  the NGINX annotation must strip the charset suffix. Re-check the ingress config.
- **Embedding model errors:** the model name must keep the `-query` suffix
  (`nvidia/nv-embedqa-e5-v5-query`) — it bakes in `input_type=query` server-side.
- **`CREATE VECTOR INDEX` / `VECTOR_SEARCH` errors on rebuild:** `PREVIEW_FEATURES = ON` is required
  (set by `01_database.sql`).

## Quick reference
| Fact | Value |
|---|---|
| SQL / DB | `localhost` · `zavahospital` (Windows auth; set the SSMS dropdown) |
| Serving | NVIDIA NIM on AKS (`aks-nvidianim`, T4 GPUs) via ingress `nim-aks.local` |
| Embeddings | `nvidia/nv-embedqa-e5-v5-query` (1024-dim) |
| Chat | `meta/llama-3.2-3b-instruct` |
| Live scripts | **03** (recommendation) · **05** (doctor-notes search) |
| Skills | `zavahospital` (build/deploy) · `demo-runbook` (presenter guide) |
