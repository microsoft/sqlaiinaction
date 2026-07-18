# `build/` — stand up the demo

Everything that takes a clean machine to a demo-ready state: install the toolchain,
start the SQL+AI container, deploy the schema/corpus/procs, and build the .NET app.
Run these from `local/` (e.g. `.\build\Build.ps1`).

## Entry points

| Script | Purpose |
|---|---|
| [`Build.ps1`](Build.ps1) | One-shot, idempotent 12-step bootstrap: toolchain → container (step 9) → AI tier (step 10) → SQL deploy (step 11) → `dotnet build` (step 12). Re-runnable; each step probes "already done?" first. |
| [`Prepare-DemoEnvironment.ps1`](Prepare-DemoEnvironment.ps1) | Single-command prep (build/provision → reset DB state → warm AI → verify → optionally start the app). |
| [`prepare-demo.ps1`](prepare-demo.ps1) | Reboot-to-demo flow with explicit readiness gates. |
| [`Resume-AfterReboot.ps1`](Resume-AfterReboot.ps1) | Non-destructive bring-back after a host reboot. |
| [`deploy-prestage.ps1`](deploy-prestage.ps1) | sa bootstrap + deploy the `sqlscripts/` set (called by `Build.ps1`, runnable on its own). |
| [`Verify-Build.ps1`](Verify-Build.ps1) | Post-build smoke checks. |
| [`Teardown-LiveSite.ps1`](Teardown-LiveSite.ps1) | Full stack teardown: AppHost + `dab-*` (via `Stop-LiveSite.ps1`), then the SQL container (via `container/Remove-AzureSqlContainer.ps1`). `-RemoveImage` / `-PruneVolumes` for a full wipe. |
| [`container/Remove-AzureSqlContainer.ps1`](container/Remove-AzureSqlContainer.ps1) | Single-purpose: remove **just** the SQL container so you can redeploy clean. Called by `Teardown-LiveSite.ps1`. |

## Subfolders

- [`container/`](container/) — stand up the SQL container and the in-container AI tier
  (Ollama + Caddy): the host-side `Start-AzureSqlContainer.ps1` / `Prepare-AiContainer.ps1` /
  `Restart-AiServices.ps1` drivers plus the `.sh` install scripts + `Caddyfile` they run
  inside the container. See [container/README.md](container/README.md).
- [`sqlscripts/`](sqlscripts/) — the deploy set, run by `deploy-prestage.ps1` in order:
  `_bootstrap_login` → `00_setup` → `01_schema` → `02_seed_corpus` +
  `02c_scale_corpus_multitenant` → `03_vector_indexes` + `03b_runbook_chunks` →
  `04a_proc_generate_mitigation` + `04b_diagnostic_procs`. Each carries its own `SET`
  preamble so it runs identically in sqlcmd, SSMS, and the MSSQL extension.

Once this succeeds, drive the demo from [`../demo/`](../demo/).
