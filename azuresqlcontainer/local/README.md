# Local demo — run it all on a laptop

Everything to run the "Azure SQL: From Database to Live Site" demo on one machine:
a single Docker container hosts SQL + Ollama + a Caddy TLS proxy, and a .NET Aspire
AppHost wires up the Blazor WASM UI and the DAB REST/MCP endpoint.

## Folders

| Folder | What it is |
|---|---|
| [`build/`](build/) | **Stand the demo up:** install the toolchain, start the SQL+AI container, deploy the schema/corpus/procs, build the app. Start here. |
| [`demo/`](demo/) | **Drive the demo on stage:** app lifecycle, the Beat scripts, and rehearsal reset/warm helpers. |
| [`diagnostics/`](diagnostics/) | Ad-hoc troubleshooting: SQL connectivity, the agent's MCP/DAB path, the REST allowlist, and the Copilot model list. |
| [`dotnet/`](dotnet/) | The live app — Aspire `AppHost/` (Blazor WASM on :8080, DAB on :8765) + the Blazor `Web/` project. Built by `build/`, run by `demo/`. |
| [`resources/`](resources/) | Static assets — `web/` is a standalone HTML mockup of the console (not wired into the running app). |

## Where to start

1. **First run:** [`build/Build.ps1`](build/Build.ps1) (one-shot bootstrap), or
   [`build/Prepare-DemoEnvironment.ps1`](build/Prepare-DemoEnvironment.ps1) for a single-command prep.
2. **On stage / rehearsal:** see [`demo/`](demo/) and the presenter script in [`../PRESENTER-RUNBOOK.md`](../PRESENTER-RUNBOOK.md).

Run scripts from this `local/` folder (e.g. `.\build\Build.ps1`, `.\demo\Start-LiveSite.ps1`).
Full technical tour + prerequisites: [`../README.md`](../README.md).
