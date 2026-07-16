# demo/ — ZavaHospital on-stage demo

A **teaching-ordered view of what [`../build/`](../build/) already deployed** — not
a second deployment. Present the scripts in order; only two of them execute.

> **In SSMS, set the database dropdown to `zavahospital` before running any script.**
> The demo scripts carry no `USE zavahospital;` — context comes from the dropdown
> (or `-d zavahospital` when run via `Run-LiveDemo.ps1`).

| # | Script | Action |
|---|--------|--------|
| 01 | `01_clinical_recommendation_building_blocks.sql` | Narrate the four building blocks — **do not execute** |
| 02 | `02_clinical_recommendation_proc.sql` | Walk the RAG proc body — **do not execute** (`CREATE OR ALTER` teaching copy of `build/sql/10`) |
| 03 | `03_call_clinical_recommendation.sql` | **EXECUTE LIVE** — RAG recommendation for a random patient via NIM chat |
| 04 | `04_doctor_notes_vector_search.sql` | Narrate note embedding + search — **do not execute** (teaching copy of `build/sql/11-13`) |
| 05 | `05_call_search_doctor_notes.sql` | **EXECUTE LIVE** — vector search over doctor notes |

| Helper | What it is |
|--------|-----------|
| `Run-LiveDemo.ps1` | Runs only the live scripts (`03`, `05`) in order; `-Pause` waits for Enter before each for stage pacing |
| `ssms_copilot_prompt.md` | Closer — the same doctor-notes search asked in plain clinician language via SSMS GitHub Copilot |

Only `03` and `05` execute (pure `EXEC` of deployed procs). Running `02`/`04`
would overwrite deployed objects. Presentation slides + UI apps are in
[`../resources/`](../resources/).
