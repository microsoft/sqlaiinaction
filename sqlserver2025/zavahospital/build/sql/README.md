# build/sql/ — ZavaHospital build scripts

The 15 numbered SQL scripts that deploy the `zavahospital` database, run in order
by [`../Deploy-ZavaHospital.ps1`](../Deploy-ZavaHospital.ps1). Scripts `00`–`01`
run against `master`; the rest run against `zavahospital`.

| # | Script | Purpose |
|---|--------|---------|
| 00 | `00_prereqs.sql` | Enable `external rest endpoint` (master) |
| 01 | `01_database.sql` | Create the database + db-scoped config (ADR, optimized locking, PREVIEW_FEATURES) |
| 02 | `02_schema.sql` | Schemas, tables, row-level security, append-only ledger |
| 03 | `03_seeding.sql` | Seed buildings, rooms, beds, providers, patients, encounters, vitals, symptoms, orders, doctor notes, alerts |
| 04 | `04_procs.sql` | Base helper procedures |
| 05 | `05_ai_model.sql` | `CREATE EXTERNAL MODEL NIMEmbeddingModel` → NIM embedding endpoint |
| 06 | `06_embedding_table.sql` | `clinical.EncounterVectors` — one `VECTOR(1024)` per encounter |
| 07 | `07_genembeddings.sql` | Generate encounter narrative embeddings via NIM |
| 08 | `08_create_vector_index.sql` | DiskANN `encounter_vector_index` |
| 09 | `09_find_similar_cases.sql` | `clinical.usp_findsimilarcases` |
| 10 | `10_clinical_recommendation.sql` | `clinical.usp_clinical_recommendation` (RAG via NIM chat) |
| 11 | `11_embeddingtable.sql` | `clinical.DoctorNotesEmbeddings` — one `VECTOR(1024)` per note |
| 12 | `12_create_notes_vector_index.sql` | DiskANN `doctornotes_vector_index` |
| 13 | `13_search_doctor_notes.sql` | `clinical.usp_search_doctor_notes` |
| 14 | `14_verify.sql` | Read-only gate — asserts every object/seed count, `RAISERROR` on failure |

The two embedding steps (`07`, `11`) make per-row NIM calls and dominate deploy
time (~20 min total). Everything is idempotent — `01` drops and recreates the DB.
