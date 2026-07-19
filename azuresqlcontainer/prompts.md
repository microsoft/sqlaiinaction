# Demo prompts — what to type, step by step

A cheat-sheet of the exact prompts to give **GitHub Copilot Chat** to drive the
"SQL and AI for Developers in Action" demo end to end. Each row shows what you
type, which skill/agent it invokes, and what it does.

- **Environment lifecycle** (build/prep/start/teardown) → the `zavalivesite-demo` skill.
- **On-stage incident triage** (Beat 4) → the `live-site-sql` agent + skill.
- Full presenter script with timings: [`demo.md`](demo.md).

> Passwords are always typed **directly in the terminal** at a masked prompt —
> never in the chat. Use the **same SA password** the container was created with.

---

## 1 · Prepare the environment (before the talk)

| Type this in Copilot Chat | Invokes | What happens |
|---|---|---|
| **`prep the demo`** | `zavalivesite-demo` | One-command prep: Build → deploy DB → Reset-ForBeat2 → warm AI → verify → start the app. Prompts for the SA password. Logs to `build\prep-run.log`. |
| `build the demo from scratch` | `zavalivesite-demo` | Runs `Build.ps1` (12-step idempotent bootstrap) only. |
| `start the SQL container` | `zavalivesite-demo` | `Start-AzureSqlContainer.ps1` — idempotent (running → no-op, stopped → start, missing → create). |
| `pull the latest image and recreate` | `zavalivesite-demo` | `Start-AzureSqlContainer.ps1 -Pull` — remove container + image, re-pull fresh, run. |
| `recreate the container` | `zavalivesite-demo` | `Start-AzureSqlContainer.ps1 -Recreate` — rebuild from the local image (e.g. move ports). |
| `test SQL connectivity` | `zavalivesite-demo` | `Test-AzureSqlConnection.ps1` — prints the Azure SQL version/edition line. |

## 2 · Reset between rehearsals

| Type this | Invokes | What happens |
|---|---|---|
| `reset for beat 2` | `zavalivesite-demo` | `Reset-ForBeat2.ps1` — rewind to "just after the incident landed." |
| `reset the agent test state` | `zavalivesite-demo` | `Reset-AgentTestState.ps1` — reset + re-insert incident 5012 in one command. |
| `warm up the AI models` | `zavalivesite-demo` | `Warmup-Ai.ps1` — preload chat + embedding models so they stay resident. |

## 3 · Run the demo (the beats)

Most beats are **manual actions in VS Code / MSSQL / SSMS** (see [`demo.md`](demo.md));
these are the ones you drive via a prompt:

| Beat | Type this | Invokes | What happens |
|---|---|---|---|
| **0 — Open** | `open the live site` | `zavalivesite-demo` | `Open-LiveSite.ps1` — browser to the On-Call Console (empty state for #5012). |
| 1 — Schema | *(manual)* | — | MSSQL ext → right-click `localhost,14330 / zavalivesitedb` → **Visualize and Design Schema**. |
| 2 — INSERT | *(manual)* | — | Run `local/demo/sqlscripts/05_create_incident.sql`, then refresh the browser. |
| 3 — Hybrid search | *(manual)* | — | Open `01c_proc_hybrid_search.sql`, run `06_hybrid_search.sql`, show the plan in SSMS. |
| 4a — DAB/MCP | *(manual)* | — | Show `04a_proc_generate_mitigation.sql` + `dotnet/AppHost/dab-config.json`. |
| **4b — Agent** | **`Mitigate incident 5012 @live-site-sql`** | `live-site-sql` | The `@`-mention forces the triage skill to load. Agent runs hybrid_search → `dx_*` diagnostics → generate_mitigation → writeback. |
| 4c — Page | *(manual)* | — | Alt-tab to the browser: AI panel populates with summary, steps, citations, badge. |
| 5 — Cloud | *(manual)* | — | Split view: local `OllamaMxbai`/`phi4-mini` vs cloud `AoaiTextEmbed3Small`/`gpt-4o-mini` (see `azure/`). |

## 4 · Tear down (after the talk)

| Type this | Invokes | What happens |
|---|---|---|
| `stop the live site` | `zavalivesite-demo` | `Stop-LiveSite.ps1` — stop the AppHost + `dab-*`, leave SQL running. |
| `remove just the SQL container` | `zavalivesite-demo` | `Remove-AzureSqlContainer.ps1` — for a clean redeploy. |
| **`tear down the demo`** | `zavalivesite-demo` | `Teardown-LiveSite.ps1` — remove AppHost + `dab-*` + the SQL container. `-RemoveImage` / `-PruneVolumes` for a full wipe. |

---

### Notes
- **Facts:** container `azsql-zavalivesite`, port **14330**, DB `zavalivesitedb`,
  preview image `sqldbpreview-…/azure-sql/db-dev:latest`.
- The environment prompts run PowerShell scripts under
  [`local/build/`](local/build/), [`local/demo/`](local/demo/), and
  [`local/diagnostics/`](local/diagnostics/). The agent uses absolute paths and
  logs long runs to a file because its terminal CWD/env don't persist between steps.
