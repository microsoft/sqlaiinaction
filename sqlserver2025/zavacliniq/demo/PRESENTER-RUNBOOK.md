# Presenter Runbook — ZavaClinIQ (outpatient, fully local)

> **For Anna (or anyone presenting).** What to *do*, what to *type*, and what to *say* —
> script by script. The script index is in [README.md](README.md); the clinician-language
> Copilot prompts are in [ssms_copilot_prompt.md](ssms_copilot_prompt.md).
>
> **What this demo proves:** an outpatient clinical assistant that does semantic vector search
> and generates a grounded, auditable care plan **entirely on a laptop** — SQL Server 2025 +
> Foundry Local, **no cloud dependency** for inference.
>
> **Ask Copilot** `walk me through the zavacliniq demo` and the `demo-runbook` skill will pace
> you through the scripts below. Build/deploy is owned by the `zavacliniq` skill.

> The `demo/` folder is a **teaching-ordered view of what `build/` already deployed** — not a
> second deployment. Present all scripts in order; **only 04 and 06 execute.** Each script has
> its own `USE zavacliniq;`.

---

## Before you start (setup)

If the environment isn't up, ask Copilot `deploy zavacliniq` / `build the zavacliniq demo`
(invokes the `zavacliniq` skill). It runs:
- `build/Setup-FoundryLocal.ps1` — installs/pins Foundry Local, loads `qwen3-embedding-0.6b` +
  `phi-4`, starts Caddy (HTTPS proxy), trusts the cert, restarts SQL.
- `build/Deploy-ZavaClinIQ.ps1` — drops + recreates `zavacliniq`, deploys schema/seed/embeddings/index/procs.

Before presenting, confirm the Foundry Local daemon is reachable and the models are warm (script
06 makes a live Phi-4 chat call through Caddy). Open the scripts in **SSMS** connected to `localhost`.

## Reset between runs

There's **no separate reset** — `Deploy-ZavaClinIQ.ps1` step 01 drops + recreates `zavacliniq`
on every run. To re-run cleanly, re-deploy. `build/Teardown-FoundryLocal.ps1` reverses the
Foundry/Caddy side for a clean model reload.

---

## The walkthrough

Two execute live (04, 06); the rest you narrate. To drive just the live ones with stage pacing:

```powershell
cd c:\sqlaiinaction\sqlserver2025\zavacliniq\demo
./Run-LiveDemo.ps1 -Pause   # waits for Enter before 04 and 06
```

### 01 — Clinical evidence building blocks · **narrate only** · [01_clinical_evidence_building_blocks.sql](01_clinical_evidence_building_blocks.sql)
- **Do:** walk the building blocks — EXTERNAL MODEL, the `VECTOR` type, embeddings, the DiskANN index. **Do not execute.**
- **Say:** *"Everything you need for AI is right here in the database engine — no external service, no data movement."*

### 02 — Security & prerequisites · **narrate only** · [02_security_and_prereqs.sql](02_security_and_prereqs.sql)
- **Do:** walk Row-Level Security + the least-privilege model grants. **Do not execute** (already configured).
- **Say:** *"Patient data is protected by RLS, and the model only has the privileges it needs."*

### 03 — Vector search proc · **narrate only** · [03_vector_search_proc.sql](03_vector_search_proc.sql)
- **Do:** walk the body of the vector-search proc (note the 3x over-fetch to compensate for post-filtering). **Do not execute** (teaching copy).
- **Say:** *"This is the retrieval half of RAG — turn a symptom into a vector and find the closest clinical evidence."*

### 04 — Run vector search · **EXECUTE LIVE (~400 ms)** · [04_call_vector_search.sql](04_call_vector_search.sql)
- **Do:** execute. Runs `content.SearchChunksByPrompt_Vector`.
- **Say:** *"A plain-English symptom — 'bad migraine, blurry vision' — and in about 400 milliseconds
  I get the most relevant SOPs, protocols, and allergy cross-references, ranked by meaning, not keywords."*
- **Audience sees:** ranked clinical evidence chunks.

### 05 — AI agent care-plan proc · **narrate only** · [05_ai_agent_care_plan_proc.sql](05_ai_agent_care_plan_proc.sql)
- **Do:** walk the RAG agent proc body — vector search → prompt assembly (`JSON_OBJECT`) → Foundry
  Local chat → JSON parse → ledger insert. **Do not execute** (teaching copy).
- **Say:** *"Now the generation half — the retrieved evidence becomes the grounding for a local LLM."*

### 06 — Run the care plan · **EXECUTE LIVE (~60–105 s)** · [06_call_ai_agent_care_plan.sql](06_call_ai_agent_care_plan.sql)
- **Do:** execute. Runs `care.usp_ai_agent_care_plan` for Art Vandelay (PT-000182).
- **While it runs:** narrate — the retrieved evidence is assembled into a prompt, sent to Phi-4
  **on this laptop** through Caddy, the JSON is parsed, and the plan is written to an append-only ledger.
- **Say:** *"A grounded, provisional care plan — assessment, contraindications, medications, follow-up —
  generated entirely on this machine and written to a tamper-evident audit ledger. Nothing left the laptop."*
- **Audience sees:** structured JSON care plan persisted to `care.CarePlanLedger`.

---

## Closer — ask it in plain clinician language (SSMS Copilot)

With the `zavacliniq` database in context, open SSMS GitHub Copilot Chat and paste (from
[ssms_copilot_prompt.md](ssms_copilot_prompt.md)):

**Search clinical evidence:**
```
In the zavacliniq database, I want to find clinical evidence (SOPs, protocols, symptom
playbooks, allergy cross-references) that's most relevant to "Bad migraine, blurry vision" —
even if the documents don't use those exact words. Show me the top 5 matches with the document
title, document type, and the matching passage of text from the document.
```

**Generate a care plan:**
```
Using the zavacliniq database, draft a provisional care plan for patient PT-000182
(Art Vandelay — 60 y/o M, BP 186/112, HR 102, allergic to penicillin, history of hypertension
and migraine with aura) who is presenting with "Bad migraine, blurry vision". Use the clinical
evidence in content.Chunk to ground the plan. Return the assessment, contraindications,
medications (name, dose, route), and follow-up as JSON, and persist the plan to the audit ledger.
```

- **Say:** *"Same flow, no vector or LLM jargon — a clinician just asks in plain language."*

---

## If it breaks
- **Script 06 times out:** `sp_invoke_external_rest_endpoint` caps at 230 s — keep prompts concise.
  Confirm the Foundry daemon is running (`foundry server start`) and models are loaded (`foundry model load`).
- **Phi-4 model-ID errors:** the proc auto-detects the machine-specific variant via `/v1/models` —
  make sure the daemon is reachable on the pinned port (`5273`).
- **HTTPS/cert failures from SQL:** re-run `Setup-FoundryLocal.ps1` (imports Caddy's root CA and
  restarts SQL). If needed, `-SkipCertTrust` is available.
- **Accidentally ran 03 or 05:** those are `CREATE OR ALTER` teaching copies — harmless (identical to
  deployed), but re-deploy if unsure.

## Quick reference
| Fact | Value |
|---|---|
| SQL / DB | `localhost` · `zavacliniq` (Windows auth, `sqlcmd -E -I`) |
| Serving | Foundry Local (daemon on port `5273`) + Caddy HTTPS proxy (8444 embed / 8445 chat) |
| Embeddings | `qwen3-embedding-0.6b` (1024-dim) |
| Chat | `phi-4` (auto-selects GPU variant) |
| Live scripts | **04** (vector search) · **06** (care plan) |
| Patient | Art Vandelay · PT-000182 |
| Skills | `zavacliniq` (build/deploy) · `demo-runbook` (presenter guide) |
