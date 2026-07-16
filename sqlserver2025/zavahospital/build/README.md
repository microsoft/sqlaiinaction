# build/ — ZavaHospital deployment

Everything needed to deploy the `zavahospital` database and its NVIDIA NIM
inference backend from scratch. Run this before presenting the [demo/](../demo/).

| Item | What it is |
|------|-----------|
| `Deploy-ZavaHospital.ps1` | One-shot deployer — runs the numbered `sql/` scripts `00` → `14` in order via `sqlcmd` (stops on first error) |
| `sql/` | The 15 numbered build scripts (schema, seed, procs, external model, embeddings, vector indexes, verify) — see [sql/README.md](sql/README.md) |
| `nvidianim/` | Stand up NVIDIA NIM (embedding + chat) on AKS with T4 GPUs and attach SQL Server to it — see [nvidianim/README.md](nvidianim/README.md) |

Typical order: deploy NIM on AKS (`nvidianim/`), then run `Deploy-ZavaHospital.ps1`
to build the database against that endpoint.
