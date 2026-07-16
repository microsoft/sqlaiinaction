# ZavaHospital cleanup — next steps (handoff)

> Written 2026-07-15 (end of session). Goal: apply the **same build/demo
> separation + gapless renumber + verify gate** to `zavahospital` that we just
> finished for `zavacliniq`. `zavacliniq` is the finished reference/template.

---

## The rule (decided this session)

- **`build/` = object + data builders only.** No `EXEC <proc>` "call/smoke"
  scripts. Embedding-*generation* scripts DO stay in build (they populate data,
  same as zavacliniq's `05_generate_embeddings.sql`). Only the scripts whose
  whole job is to `EXEC` a proc get removed.
- **`demo/` = the canonical "run live" scripts** (may also contain `CREATE`
  copies that are shown-not-run for teaching).
- **No `USE <db>;`** in any object/proc/data/call script — rely on `-d` / the
  connection context so the scripts stay Azure SQL Database compatible.
  EXCEPTIONS that keep `USE master`: the create-DB script (`01_database.sql`)
  and the server-level `nvidianim/sql/00_setup.sql` + `03_enable_rest_endpoint.sql`
  (`sp_configure`). `USE MODEL` in `AI_GENERATE_EMBEDDINGS` is NOT a USE-db
  statement — leave it.
- Every build script gets a consistent header:
  `ZavaHospital – Step N: <Title>` + a `Run against:` line.

---

## What "done" looks like (mirror of zavacliniq)

zavacliniq now = gapless `build/00`–`10`, where `10_verify.sql` is a read-only
gate (asserts every object + seed set, `RAISERROR` sev 16 so `sqlcmd -b` stops
the deploy). Deploy script has zero exclusions — every numbered script runs.
Do the same here.

---

## Step 1 — Delete the EXEC-proc "call" scripts from `build/sql/`

Current `build/sql/` (19 files):
`00_prereqs, 01_database, 02_schema, 03_seeding, 04_procs, 05_call_procs,
06_dbcreds, 07_ai_model, 08_embedding_table, 09_genembeddings,
10_create_vector_index, 11_find_similar_cases, 12_clinical_recommendation,
13_call_recommendation, 14_embeddingtable, 15_create_notes_vector_index,
16_search_doctor_notes, 17_call_search_doctor_notes, zavaces.sql`

Delete these three (all pure `EXEC` — verify each is only a call/smoke test
before removing):
- `13_call_recommendation.sql`  → duplicate of `demo/03_call_clinical_recommendation.sql`
- `17_call_search_doctor_notes.sql` → duplicate of `demo/05_call_search_doctor_notes.sql`
- `05_call_procs.sql` → operational smoke test of `04_procs.sql`. **Read it first**
  to confirm it does no unique setup; if it only `EXEC`s, delete it.

`zavaces.sql` = Azure-only, leave it out of the numbered set (as today).

**KEEP** the embedding-generation scripts (`09_genembeddings.sql`,
`14_embeddingtable.sql`) — they populate data via NIM, analogous to zavacliniq
`05`. They are NOT call scripts.

Use `Remove-Item` (git is **NOT** on the pwsh PATH — no `git mv`/`git rm`).

## Step 2 — Renumber `build/sql/` contiguous (00–14, + new 15_verify)

| new | was | file |
|--|--|--|
| 00 | 00 | `00_prereqs.sql` |
| 01 | 01 | `01_database.sql` |
| 02 | 02 | `02_schema.sql` |
| 03 | 03 | `03_seeding.sql` |
| 04 | 04 | `04_procs.sql` |
| 05 | 06 | `06_dbcreds.sql` (uses `-v MasterKeyPassword`) |
| 06 | 07 | `07_ai_model.sql` |
| 07 | 08 | `08_embedding_table.sql` |
| 08 | 09 | `09_genembeddings.sql` (calls NIM) |
| 09 | 10 | `10_create_vector_index.sql` |
| 10 | 11 | `11_find_similar_cases.sql` (proc) |
| 11 | 12 | `12_clinical_recommendation.sql` (proc, calls NIM chat) |
| 12 | 14 | `14_embeddingtable.sql` (doctor-notes embeddings, calls NIM) |
| 13 | 15 | `15_create_notes_vector_index.sql` |
| 14 | 16 | `16_search_doctor_notes.sql` (proc) |
| **15** | *new* | **`15_verify.sql`** (build the verify gate) |

Use `Move-Item` for renames. Rename in an order that avoids clobbering
(e.g. ascending target numbers, or rename to temp names first).

## Step 3 — Author `15_verify.sql` (new)

Model it on `zavacliniq/build/10_verify.sql`. Assert (check real object names in
the scripts first):
- `02_schema` tables present + row counts > 0 for seed data (`03_seeding`)
- encounter/case embeddings populated (`08→07` table filled by `09→08`)
- doctor-note embeddings populated (`14→12` table)
- external model / DB-scoped creds registered (`07_ai_model`, `06_dbcreds`)
- both vector indexes exist (`sys.vector_indexes`: encounter index + notes index)
- procs exist: `find_similar_cases`, `clinical_recommendation`, `search_doctor_notes`
- `RAISERROR('... FAILED ...',16,1,@fail)` at the end so `-b` aborts.

Header preamble not needed for correctness, but `sqlcmd` defaults
`QUOTED_IDENTIFIER OFF` — deploy already passes `-I`, keep it.

## Step 4 — Update `Deploy-ZavaHospital.ps1`

- `$steps` → the new contiguous `00`–`15` set (add `15_verify.sql` last; drop the
  now-deleted `05_call_procs`/`13`/`17`). Keep `-E -I -b -v MasterKeyPassword=...`.
- Update the `.DESCRIPTION` / step comment (mention the verify gate, like
  zavacliniq's does now).
- `00`/`01` run against `master`; the rest `-d zavahospital`.

## Step 5 — Fix `demo/03` and `demo/05` (USE removal)

`demo/03_call_clinical_recommendation.sql` and
`demo/05_call_search_doctor_notes.sql` **still contain `USE zavahospital;`** —
remove those lines for Azure-portability consistency (rely on `-d`).
`demo/Run-LiveDemo.ps1` runs only `03` + `05` (the EXECUTE-LIVE pair); the other
demo scripts are do-not-execute CREATE copies.

## Step 6 — Update docs

- `sqlserver2025/zavahospital/readme.md` — setup table (renumber), "through NN"
  hint, add the `15_verify` row, repoint any `build/13`/`build/17` demo refs to
  `demo/03`/`demo/05`.
- `.github/skills/zavahospital/SKILL.md` — execution order (renumber + add
  `15_verify`), demo block.
- `sqlserver2025/README.md` — the zavahospital "where to start" bullets, if any
  reference the old numbers.

## Step 7 — Verify

1. `Test-Path` every step file in the deploy `$steps`.
2. Parse-check: `[System.Management.Automation.Language.Parser]::ParseFile(...)`.
3. Repo-wide grep for **old** filenames (use explicit globs like
   `sqlserver2025/zavahospital/**/*.sql`, NOT a bare directory — bare-dir
   `includePattern` gives false-negative empties). Catch dangling refs in
   readme/SKILL/deploy and in-script self-references.
4. Run the deploy against localhost (NIM on AKS must be reachable for the
   embedding scripts `08→...`, `12→...` and the chat proc). Confirm `15_verify`
   prints all PASS and `exit=0`.

---

## Environment gotchas (bit us this session)

- **git is NOT on the pwsh PATH** — use `Move-Item`/`Remove-Item`, never `git mv`.
- **sqlcmd needs `-I`** (QUOTED_IDENTIFIER ON) for vector index + JSON constraints.
- Terminal pasted/multi-line commands frequently **truncate / drop to a `>>`
  continuation prompt** — keep verification commands compact single-line; verify
  results with `Test-Path`/file reads, not by trusting the echo.
- `grep_search` with a **bare-directory** `includePattern` returns false-negative
  empty — always use an explicit `*.sql`/`**` glob.
- NIM endpoints (AKS GPU) differ from Foundry Local; embeddings vs chat are
  different URLs. Confirm reachability before the embedding/chat scripts.
- All changes are uncommitted on branch `bw` — user handles the git commit.

## Reference: what was completed for zavacliniq (the template)

- Deleted `08_example_vector_search`, `10_care_plan_prompt` (EXEC dups of
  `demo/04` + `demo/06`) and `11_patient_care_plan_archive` (orphan 500 GB
  storage test, zero consumers).
- Renumbered `09→08`, `12→09`; added `10_verify.sql`; gapless `00`–`10`.
- Consistent `Step N` headers + `Run against:` on every build script.
- Updated `Deploy-ZavaClinIQ.ps1`, `zavacliniq/readme.md`,
  `.github/skills/zavacliniq/SKILL.md`, `sqlserver2025/README.md`.
- Deployed clean: 15 docs / 40 chunks / 40 distinct fresh embeddings, 25 clinics,
  10 states, 6 vitals, both procs; `10_verify` all PASS, `exit=0`.
