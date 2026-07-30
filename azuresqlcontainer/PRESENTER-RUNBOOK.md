# Presenter Runbook — Azure SQL: From Database to Live Site

> **For Anna (or anyone presenting).** The single source of truth for this demo — what to
> *do*, what to *type*, and what to *say*, beat by beat — plus the full prompt catalog and
> environment lifecycle. (This file folds in the former `demo.md` and `prompts.md`.)
>
> **What this demo proves:** one Azure SQL row, surfaced through DAB over two protocols
> (REST + MCP), grounds an AI agent that triages a live incident and writes the mitigation
> back — and the web page lights up. **Total: ~6:30.**
>
> **Ask Copilot** `walk me through the live-site demo` and the `demo-runbook` skill will
> pace you through the beats below. Companion architecture reference: [README.md](README.md).

## Three surfaces the audience sees
1. **Zava On-Call Console** — Blazor WASM page (served locally by the Aspire AppHost, reads DAB REST).
2. **MSSQL extension** in VS Code — queries, Schema Designer, DAB config, deployment.
3. **GitHub Copilot Chat** (agent mode) — the `live-site-sql` agent, talking to DAB over MCP.

One DAB. Two protocols (REST + MCP). Same row. The website is the **frame**; SQL + the agent
are what makes it real.

---

## Prompt catalog — what to type in Copilot Chat, step by step

The exact prompts that drive the demo. **Environment lifecycle** (build/prep/start/teardown)
invokes the `zavalivesite-demo` skill; **on-stage incident triage** (Beat 4) invokes the
`live-site-sql` agent + skill. Passwords are always typed **directly in the terminal** at a
masked prompt — never in chat. Use the **same SA password** the container was created with.

### 1 · Prepare the environment (before the talk)

| Type in Copilot Chat | Invokes | What happens |
|---|---|---|
| **`prep the demo`** | `zavalivesite-demo` | One-command prep: Build → deploy DB → Reset-ForBeat2 → warm AI → verify → start the app. Prompts for the SA password. Logs to `build\prep-run.log`. |
| `build the demo from scratch` | `zavalivesite-demo` | Runs `Build.ps1` (12-step idempotent bootstrap) only. |
| `start the SQL container` | `zavalivesite-demo` | `Start-AzureSqlContainer.ps1` — idempotent (running → no-op, stopped → start, missing → create). |
| `pull the latest image and recreate` | `zavalivesite-demo` | `Start-AzureSqlContainer.ps1 -Pull` — remove container + image, re-pull fresh, run. |
| `recreate the container` | `zavalivesite-demo` | `Start-AzureSqlContainer.ps1 -Recreate` — rebuild from the local image (e.g. move ports). |
| `test SQL connectivity` | `zavalivesite-demo` | `Test-AzureSqlConnection.ps1` — prints the Azure SQL version/edition line. |

### 2 · Reset between rehearsals

| Type in Copilot Chat | Invokes | What happens |
|---|---|---|
| `reset the agent test state` | `zavalivesite-demo` | `Reset-AgentTestState.ps1` — reset + re-insert incident 5012 in one command (do this before Beat 4). |
| `reset for beat 2` | `zavalivesite-demo` | `Reset-ForBeat2.ps1` — rewind to "just after the incident landed." |
| `warm up the AI models` | `zavalivesite-demo` | `Warmup-Ai.ps1` — preload chat + embedding models so they stay resident. |

### 3 · Run the demo (the prompt-driven beats)

Most beats are **manual actions in VS Code / MSSQL / SSMS** (see the walkthrough below); these
are the ones you drive via a prompt:

| Beat | Type in Copilot Chat | Invokes | What happens |
|---|---|---|---|
| **0 — Open** | `open the live site` | `zavalivesite-demo` | `Open-LiveSite.ps1` — browser to the On-Call Console (empty state for #5012). |
| **2 — Insert (test helper)** | `insert incident 5012` | `zavalivesite-demo` | `Insert-Incident.ps1` — securely prompts for the SA password if needed, then runs the five-feature INSERT. |
| **3 — Search (test helper)** | `run hybrid search for incident 5012` | `zavalivesite-demo` | `Run-HybridSearch.ps1` — runs the hybrid-search query and prints the result set; show the actual plan manually in SSMS. |
| **4b — Agent** | **`Mitigate incident 5012 @live-site-sql`** | `live-site-sql` | The `@`-mention forces the triage skill to load. Agent runs hybrid_search → `dx_*` diagnostics → generate_mitigation → writeback. |

### 4 · Tear down (after the talk)

| Type in Copilot Chat | Invokes | What happens |
|---|---|---|
| `stop the live site` | `zavalivesite-demo` | `Stop-LiveSite.ps1` — stop the AppHost + `dab-*`, leave SQL running. |
| `remove just the SQL container` | `zavalivesite-demo` | `Remove-AzureSqlContainer.ps1` — for a clean redeploy. |
| **`tear down the demo`** | `zavalivesite-demo` | `Teardown-LiveSite.ps1` — remove AppHost + `dab-*` + the SQL container. `-RemoveImage` / `-PruneVolumes` for a full wipe. |

---

## The flow at a glance

| # | Beat | Time | Window | Audience sees |
|---|---|---|---|---|
| 0 | Open on the website | 0:00–0:20 | Browser | Empty console awaiting incident #5012. |
| 1 | Schema check | 0:20–1:00 | MSSQL ext (Schema Designer) | Canvas of the 6 demo tables. Optional: Copilot Chat describes the schema in English. |
| 2 | Five-feature INSERT → refresh | 1:00–2:00 | MSSQL ext + editor + browser | AlertPayload populates, three regex-derived chips light up, embedding length verified. |
| 3 | Hybrid search: two indexes, one statement | 2:00–3:00 | MSSQL ext + SSMS (plan) | Vector Index Seek on `vec_archive_embedding` (DiskANN) AND Index Seek on `ix_runbook_tags`. |
| 4 | DAB → MCP → agent loop → page lights up | 4:30–6:00 | Editor + Copilot Chat + browser | Agent runs the protocol; AI panel fills with summary, steps, citations, diagnostics badge. |
| 5 | Same page, cloud-hosted backend | 6:00–6:30 | MSSQL ext split + browser | Local `phi4-mini` vs Hyperscale `gpt-4o-mini`; same row, same page shape. |

*(Append-only ledger discussion lives in the architecture talk — see [README.md](README.md).)*

---

## Before you start (setup)

Run these in **Copilot Chat** (see the prompt catalog above). Type the SA password **only at
the masked terminal prompt**, never in chat.

1. `prep the demo` — one-command prep (build → deploy DB → reset → warm AI → verify → start).
2. `open the live site` — opens the On-Call Console (empty state for incident 5012).

**Post-reboot fast path** (from `local/`): `docker start azsql-zavalivesite` → `reset for beat 2`
→ `warm up the AI models` → `open the live site`. If the container is missing, run
`prep the demo` once, then resume from Beat 0.

## Reset between runs

- `reset the agent test state` — reset + re-insert incident 5012 in one command (before Beat 4).
- `reset for beat 2` — rewind to "just after the incident landed."

---

## The walkthrough

### Beat 0 — Open on the website · 0:20 · Browser
- **Do:** `open the live site` (browser to the On-Call Console).
- **Say:** *"This is the on-call console. In the next six minutes, the SQL that makes this
  page real will light it up — starting with one INSERT."*
- **Audience sees:** the empty console awaiting incident #5012; no incident banner or details yet.

### Beat 1 — Schema check · 0:40 · MSSQL extension
- **Do:** right-click connection `localhost,14330 / zavalivesitedb` → **Visualize and Design Schema**.
- **Say:** *"Six demo tables, one data story."*
- **Audience sees:** `Incident`, `IncidentArchive`, `Runbook`, `RunbookChunk`, `AppLog`, `PayrollBatch`.
- *Optional (internet):* ask the embedded Copilot Chat to summarize the schema in plain English.

### Beat 2 — Five-feature INSERT → refresh · 1:00 · MSSQL extension + browser
- **Do:** open [local/demo/sqlscripts/05_create_incident.sql](local/demo/sqlscripts/05_create_incident.sql),
  run the INSERT batch, then run the one-line verify query in the same file. Alt-tab to the browser and **refresh**.
- **Test helper:** in Copilot Chat, type `insert incident 5012` to run the same SQL through
  `Insert-Incident.ps1`; type the SA password only at the masked terminal prompt.
- **Say:** *"One statement just used the native JSON type, REGEXP_MATCHES, FOR JSON shaping, and
  AI_GENERATE_EMBEDDINGS — five SQL Server 2025 features to create this incident row."*
- **Audience sees:** AlertPayload populates; three regex-derived chips light up (`1205`, `9114.10212`,
  `LCK_M_X`); embedding length verified in the editor.

### Beat 3 — Hybrid search: two indexes, one statement · 1:00 · MSSQL extension + SSMS
- **Do:** open [local/demo/sqlscripts/01c_proc_hybrid_search.sql](local/demo/sqlscripts/01c_proc_hybrid_search.sql)
  and point to the vector side (`vector_distance` over `vec_archive_embedding`) UNION ALL the JSON side
  (`OPENJSON` over `Runbook.Tags`). Run [local/demo/sqlscripts/06_hybrid_search.sql](local/demo/sqlscripts/06_hybrid_search.sql)
  and show the actual plan **in SSMS**.
- **Test helper:** in Copilot Chat, type `run hybrid search for incident 5012` to execute the
  query through `Run-HybridSearch.ps1`; type the SA password only at the masked terminal prompt.
- **Say:** *"Same query, two specialized index families, one optimizer plan. I'm showing the plan
  in SSMS because VS Code plan rendering for vector operators is still inconsistent."*
- **Audience sees:** in the plan — **Vector Index Seek** on `vec_archive_embedding` (DiskANN) AND
  **Index Seek** on `ix_runbook_tags`.

### Beat 4 — DAB → MCP → agent loop → page lights up · 1:30 · Editor + Copilot Chat + Browser

**4a — Show the contract (Editor).**
- **Do:** open [local/build/sqlscripts/04a_proc_generate_mitigation.sql](local/build/sqlscripts/04a_proc_generate_mitigation.sql)
  (signature + JSON writeback shape), then [local/dotnet/AppHost/dab-config.json](local/dotnet/AppHost/dab-config.json)
  (`runtime.rest`, `runtime.mcp`, and the stored-proc entities `GenerateMitigation`, `DxIndexExists`,
  `DxResourcePressure`, `DxDeadlockRecent`).
- **Say:** *"DAB is the contract layer: Blazor reads incidents from `/api`, and the agent uses `/mcp`
  on the same DAB service — one config, two protocols."*

**4b — Run the agent (Copilot Chat, agent mode).**
- **Do:** open a **new chat**, select the `live-site-sql` agent, and type the literal prompt:

  ```
  Mitigate incident 5012 @live-site-sql
  ```

  The `@`-mention forces the triage skill to load — own that choice on stage.
- **While it runs (~70 s on phi4-mini, CPU):** keep `04a_proc_generate_mitigation.sql` open and walk
  the RAG prompt assembly (hybrid-search hits + runbook chunks), the `sp_invoke_external_rest_endpoint`
  chat call, and the HARD SAFETY CONSTRAINTS guardrail — the wait *is* the teaching moment.
- **Say:** *"The agent grounded each step in corpus evidence plus live diagnostics from the same database."*
- **Audience sees:** after the response, the Chat Debug View shows the tool sequence:
  `hybrid_search` → `dx_index_exists` → `dx_resource_pressure` → `dx_deadlock_recent` → `generate_mitigation`.

**4c — Confirm the page (Browser).**
- **Do:** alt-tab to the browser (it polls DAB REST every ~2 s — no manual refresh needed).
- **Audience sees:** AI panel fills with mitigation summary, steps, citations, and a
  "validated by 3 live diagnostics" badge.

### Beat 5 — Same page, cloud-hosted backend · 0:30 · Editor split + MSSQL extension
- **Do:** split-view [local/build/sqlscripts/04a_proc_generate_mitigation.sql](local/build/sqlscripts/04a_proc_generate_mitigation.sql)
  vs [azure/sqlscripts/04a_proc_generate_mitigation.sql](azure/sqlscripts/04a_proc_generate_mitigation.sql) —
  identical shape, only the endpoint/credential target differs (local Ollama `phi4-mini` vs cloud AOAI `gpt-4o-mini`).
  On the Hyperscale connection run:

  ```sql
  SELECT  IncidentId,
          JSON_VALUE(ProposedMitigation,    '$.summary') AS direct_summary,
          JSON_VALUE(ProposedMitigation_v2, '$.summary') AS gateway_summary
  FROM    dbo.Incident
  WHERE   IncidentId = 5012;
  ```
- **Say:** *"Same row, same JSON contract, local and cloud. In production the page lives in
  SWA/App Service and DAB in Container Apps — lift-and-shift."*

---

## If it breaks
- **Agent doesn't call the tools / free-forms an answer:** confirm you selected the `live-site-sql`
  agent and kept the `@live-site-sql` mention — that forces deterministic skill load.
- **Mitigation slow or times out:** the chat model is `phi4-mini` on CPU (~74 s warm). Run
  `warm up the AI models` before the beat; never swap in `phi4` (14B) — it exceeds the timeout.
- **Page didn't update:** it polls every ~2 s; give it a beat. If still empty, re-run
  `reset the agent test state` and re-run Beat 4b.
- **Container missing after reboot:** `prep the demo` once, then resume from Beat 0.

Tear down after the talk with `tear down the demo` (or `stop the live site` to leave SQL
running) — see the prompt catalog above.

## Quick reference
| Fact | Value |
|---|---|
| Container / port / DB | `azsql-zavalivesite` · **14330** · `zavalivesitedb` |
| Preview image | `sqldbpreview-…/azure-sql/db-dev:latest` |
| Incident | **5012** (SEV1) |
| Chips (regex-derived) | `1205`, `9114.10212`, `LCK_M_X` |
| Local models | chat `phi4-mini` · embed `mxbai-embed-large` (1024-dim) |
| Cloud models | chat `gpt-4o-mini` · embed `AoaiTextEmbed3Small` |
| Agent / skill | `live-site-sql` (triage) · `zavalivesite-demo` (lifecycle) |

> The environment prompts run PowerShell scripts under `local/build/`, `local/demo/`, and
> `local/diagnostics/`. The agent uses absolute paths and logs long runs to a file because its
> terminal CWD/env don't persist between steps.
