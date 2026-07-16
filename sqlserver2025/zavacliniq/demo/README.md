# demo/ — ZavaClinIQ on-stage demo

A **teaching-ordered view of what [`../build/`](../build/) already deployed** — not
a second deployment. Present the scripts in order; only two of them execute. Each
script includes `USE zavacliniq;`, so it sets its own database context in SSMS.

| # | Script | Action |
|---|--------|--------|
| 01 | `01_clinical_evidence_building_blocks.sql` | Narrate the building blocks (EXTERNAL MODEL, VECTOR, embeddings, index) — **do not execute** |
| 02 | `02_security_and_prereqs.sql` | Walk RLS + least-privilege model grants — **do not execute** (already configured) |
| 03 | `03_vector_search_proc.sql` | Walk the vector-search proc body — **do not execute** (teaching copy) |
| 04 | `04_call_vector_search.sql` | **EXECUTE LIVE** — vector search → ranked clinical evidence (~400ms) |
| 05 | `05_ai_agent_care_plan_proc.sql` | Walk the RAG agent proc body — **do not execute** (teaching copy) |
| 06 | `06_call_ai_agent_care_plan.sql` | **EXECUTE LIVE** — full RAG care plan for Art Vandelay (~60–105s) |

| Helper | What it is |
|--------|-----------|
| `Run-LiveDemo.ps1` | Runs only the live scripts (`04`, `06`) in order; `-Pause` waits for Enter before each for stage pacing |
| `ssms_copilot_prompt.md` | Closer — the same care-plan flow asked in plain clinician language via SSMS GitHub Copilot |

Only `04` and `06` execute (pure `EXEC` of deployed procs). The narration scripts
create nothing that isn't already deployed. Presentation slides + the tablet UI are
in [`../resources/`](../resources/).
