# Repository backlog

## SQLCMD-mode audit — remove `:setvar` / `:r` / `:on error` / `$(var)` dependencies

**Goal:** every `.sql` script in the repo should run **as-is** in `sqlcmd`, SSMS,
and the VS Code MSSQL extension — with **no SQLCMD mode required** (no `:setvar`,
`:r`, `:on error`, `:connect`; no bare `$(var)` tokens except where a script is
run *exclusively* by automation via `sqlcmd -v`).

**Done:**
- `azuresqlcontainer/` — the `azure/sqlscripts/` reference scripts (`03_external_model.sql`,
  `04a_proc_generate_mitigation.sql`) were converted to plain editable placeholders
  (`YOUR-AOAI.openai.azure.com` / `YOUR-APIM.azure-api.net`). `local/` had none
  (its one `$(var)` is `_bootstrap_login.sql`'s `-v`-injected password, automation-only,
  and `02_seed_corpus.sql`'s `$(redis-cli…)` is literal corpus text protected by `sqlcmd -x`).

**To do — audit the other demo folders:**
- `hyperscale/` — `schema/`, `scripts/`, and `vector_index_bench/` `.sql` files
  reference "Run with sqlsim" and may use `:setvar` / `$(...)`.
- `sqlserver2025/` — `zavacliniq/` and `zavahospital/` `.sql` scripts.

For each: replace `:setvar` + `$(var)` with editable literal placeholders (or
plain `DECLARE`), drop `:on error exit` in favor of the client's error handling,
and confirm the script parses in the MSSQL extension without SQLCMD mode.
