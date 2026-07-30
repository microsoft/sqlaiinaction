# `demo/` — drive the demo on stage

The on-stage and rehearsal scripts. Assumes [`../build/`](../build/) has already stood
the environment up. Run these from `local/` (e.g. `.\demo\Start-LiveSite.ps1`).
The full presenter script is [`../PRESENTER-RUNBOOK.md`](../PRESENTER-RUNBOOK.md).

## App lifecycle

| Script | Purpose |
|---|---|
| [`Start-LiveSite.ps1`](Start-LiveSite.ps1) / [`Stop-LiveSite.ps1`](Stop-LiveSite.ps1) | Start/stop the Aspire AppHost (Blazor WASM + DAB). |
| [`Open-LiveSite.ps1`](Open-LiveSite.ps1) | Open the browser to the running page. |

## On-stage actions

| Script | Purpose |
|---|---|
| [`Insert-Incident.ps1`](Insert-Incident.ps1) | Beat 1: the five-feature INSERT that creates incident 5012. |
| [`Run-HybridSearch.ps1`](Run-HybridSearch.ps1) | Beat 3 test helper: run the hybrid-search query and print its result set. |
| [`Generate-Mitigation.ps1`](Generate-Mitigation.ps1) | Beat 4 fallback — run mitigation from the shell instead of the agent. |

## Reset / warm between rehearsals

| Script | Purpose |
|---|---|
| [`Reset-ForBeat2.ps1`](Reset-ForBeat2.ps1) | Rewind to "just after the incident landed." |
| [`Reset-AgentTestState.ps1`](Reset-AgentTestState.ps1) | One-command reset + re-insert 5012 for manual agent testing. |
| [`Reset-Incident.ps1`](Reset-Incident.ps1) | Wipe 5012 and re-seed. |
| [`Warmup-Ai.ps1`](Warmup-Ai.ps1) | Warm the models so they stay resident during the talk. |

## `sqlscripts/`

The on-stage T-SQL: `05_create_incident` (Beat 1) → `06_hybrid_search` (Beat 2) →
`07_log_timeline` (Beat 3), plus `01c_proc_hybrid_search` (the teaching view of the
proc opened in Beat 3) and `_reset_for_beat2` (rewind helper).
