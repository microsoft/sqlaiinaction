# NVIDIA NIM on AKS — SQL Server 2025 Vector Search + Chat Completions

Deploy NVIDIA NIM inference microservices on Azure Kubernetes Service with T4 GPUs, then call them from SQL Server 2025 using `AI_GENERATE_EMBEDDINGS` and `sp_invoke_external_rest_endpoint`.

## Architecture

```
SQL Server 2025 (localhost)
  ├── AI_GENERATE_EMBEDDINGS() ──→ NIM Embedding (T4 #1)
  └── sp_invoke_external_rest_endpoint ──→ NIM Chat (T4 #2)

AKS Cluster: aks-nvidianim (westus2)
  ├── System node pool: 2x Standard_DS2_v2 (ingress, system pods)
  └── GPU node pool: 2x Standard_NC4as_T4_v3
        ├── T4 #1: nvcr.io/nim/nvidia/nv-embedqa-e5-v5:latest (1024 dims)
        └── T4 #2: nvcr.io/nim/meta/llama-3.2-3b-instruct:latest
```

Ingress via AKS App Routing (managed NGINX) with TLS:
- `https://nim-aks.local/v1/embeddings` → embedding model
- `https://nim-aks.local/v1/chat/completions` → chat model

The hostname `nim-aks.local` resolves via Windows hosts file to the AKS ingress IP. A self-signed TLS certificate (CN=nim-aks.local) is imported into both the K8s cluster and the Windows Trusted Root store.

> **Note — intended target is AKS on Azure Local.** The real-world scenario for this
> demo is inpatient/on-premises: NIM runs on **AKS on Azure Local** (Azure Arc-enabled
> Kubernetes on the hospital's own hardware) so patient data never leaves the network.
> To keep the demo reproducible without standing up an entire Azure Local machine, we
> run the equivalent workload on **AKS in Azure** instead. The SQL Server 2025 side —
> `EXTERNAL MODEL`, `AI_GENERATE_EMBEDDINGS`, `sp_invoke_external_rest_endpoint`, vector
> search — is identical either way; only where the AKS cluster physically lives changes.

## Prerequisites

- Azure subscription with **8 vCPUs of NCASv3_T4 quota** (GPU pool) **plus ~4 vCPUs of standard Dv2/DSv2** (2-node system pool) in westus2
- **NGC API key** from https://org.ngc.nvidia.com/ (Setup → API Key)
- **Windows PowerShell 5.1+ (or PowerShell 7 on Windows)** — all scripts here are `.ps1` and use Windows-only cmdlets (`Import-Certificate`, `New-SelfSignedCertificate`, `Start-Process -Verb RunAs`)
- Azure CLI (`az`) installed and logged in
- **kubectl** — auto-installed by `create-aks-cluster.ps1` (via `az aks install-cli`) on the cluster-owner machine. On an additional machine it is needed only to auto-detect the ingress IP; skip it entirely by passing `Join-NimClient.ps1 -IngressIP <ip>`.
- SQL Server 2025 instance (localhost, Windows auth)
- Ability to run elevated — the client scripts (`Join-NimClient.ps1`, `Remove-NimClient.ps1`, `switch-hostname.ps1`) prompt for admin/UAC to edit the Windows hosts file and the Trusted Root store
- **Public TLS certificate for additional machines** — obtain the existing `k8s\tls.cer` from the cluster owner over an authenticated channel. Join no longer downloads or trusts certificates from an unauthenticated endpoint. OpenSSL is needed only for cluster-owner certificate generation.

## Quick Start

**Two deploy paths — pick one:**
- **First-time / cluster owner** — stand up AKS + NIM, then the SQL side. Use the one-shot `Setup-NimOnAks.ps1`, or run steps 1-6 below. Do this **once**, on the machine that owns the cluster.
- **Additional demo machine (AKS already exists)** — do **not** re-run `Setup-NimOnAks.ps1` and do **not** redeploy: that regenerates the TLS cert and breaks the first machine's trust. Attach this machine with `Join-NimClient.ps1` — see [Additional demo machine](#additional-demo-machine-aks-already-deployed) — then deploy the SQL side.

### One-shot (recommended, first-time / cluster owner)

```powershell
cd build\nvidianim
$env:NGC_API_KEY = 'nvapi-your-key-here'
.\Setup-NimOnAks.ps1 -Subscription '<azure-subscription-guid>'
```

`Setup-NimOnAks.ps1` chains steps 1-4 below: creates the AKS cluster, deploys
the NIM containers, **waits for both pods to be Ready** (`kubectl rollout status`,
for the 5-10 min model download), then switches to `nim-aks.local`. Add `-Test`
to verify both endpoints, or `-SkipClusterCreate` to reuse an existing cluster.
It runs no SQL — deploy the SQL side afterward with `..\Deploy-ZavaHospital.ps1`.

> **Disclaimer — run this only once, on the cluster owner.** `Setup-NimOnAks.ps1`
> (and `switch-hostname.ps1`) regenerate the TLS cert and re-push it to the cluster.
> If the AKS cluster already exists, a second demo machine must **not** run them —
> use `Join-NimClient.ps1` instead (next section).

To run the steps individually instead:

### 1. Create AKS Cluster + GPU Nodes

```powershell
cd build\nvidianim
.\create-aks-cluster.ps1
```

Creates resource group `rg-nvidianim-westus2`, AKS cluster with 1 CPU system node + 2 T4 GPU nodes, installs NVIDIA device plugin, configures kubectl.

The cluster is created with `--node-os-upgrade-channel NodeImage`, so AKS keeps the
node OS images current automatically — the cluster self-patches host-kernel CVEs
without any manual step. (Kernel fixes ship in new AKS node images, not in the NIM
container manifests, because containers share the host kernel. The faster
`SecurityPatch` channel isn't supported on Azure Linux GPU VMs, so `NodeImage` is the
correct channel here.)

### 2. Deploy NIM Containers

```powershell
$env:NGC_API_KEY = 'nvapi-your-key-here'
.\deploy-nim.ps1
```

Creates NGC pull secret + API key secret, deploys both NIM pods (embedding + chat), sets up ingress routing.

### 3. Wait for Models to Load

```powershell
kubectl get pods -w
```

NIM containers download models on first start (~5-10 min). Wait until both pods show `Ready 1/1`.

### 4. Switch to Local Hostname

```powershell
.\switch-hostname.ps1 -NewHostname nim-aks.local
```

Generates a self-signed TLS cert, updates K8s ingress + TLS secrets, adds a Windows hosts file entry, imports the cert to Windows Trusted Root, and points the NIM helper scripts (`deploy-nim.ps1`) at the new hostname. It runs **no SQL** and does not touch `build/sql/*` — the build scripts own the endpoint URL (`nim-aks.local` is a fixed alias). Requires admin elevation for the hosts file and cert store.

### 5. Test Endpoints

```powershell
.\test-embedding.ps1          # https://nim-aks.local (default)
.\test-chat.ps1                # https://nim-aks.local (default)
```

Both hit `https://nim-aks.local` and rely on the hosts entry + trusted cert set up
in step 4 (or by `Join-NimClient.ps1` on an additional machine).

### 6. Deploy the ZavaHospital database

With NIM reachable at `nim-aks.local`, deploy the SQL side with the parent build
set — see [`../../readme.md`](../../readme.md). `build/sql/05_ai_model.sql`
registers the `NIMEmbeddingModel` EXTERNAL MODEL against this endpoint; the
embedding and chat paths are exercised by the numbered build scripts and
asserted by `build/sql/14_verify.sql`.

> **Deploy time:** a full `Deploy-ZavaHospital.ps1` run takes **~20 minutes**
> (measured 00:20:29 wall-clock). The two embedding steps dominate — `07_genembeddings.sql`
> (5,000 encounter vectors) and `11_embeddingtable.sql` (~6,690 doctor-note embeddings)
> make ~11,700 per-row NIM calls against the T4 embedding endpoint. Everything else
> (schema, seeding, procs, vector indexes, verify) is a small fraction of the total.

### Additional demo machine (AKS already deployed)

When the cluster + NIM were already stood up on another computer (by
`Setup-NimOnAks.ps1`), attach **this** machine's SQL Server without touching the
cluster. Do **not** run `Setup-NimOnAks.ps1` / `switch-hostname.ps1` here — they
would regenerate the TLS cert and break the first machine.

First obtain the existing **public** `k8s\tls.cer` from the cluster owner over an
authenticated channel. Do not copy `tls.key` or `tls.pfx`, regenerate the
certificate, or download a certificate from the untrusted endpoint to establish
trust. Name and validity checks alone cannot authenticate a certificate.

```powershell
cd build\nvidianim

# Use the public certificate received from the cluster owner.
# The ingress IP is still auto-detected (kubectl / az):
.\Join-NimClient.ps1 -CertificatePath .\tls.cer -Subscription <azure-subscription-guid> -RestartSql -Test
```

> If this machine has no kubectl/az context, add `-IngressIP <aks-ingress-ip>`
> (just a value you read on the cluster machine with
> `kubectl get ingress nim-ingress`). `-CertificatePath .\tls.cer` is still required.

`Join-NimClient.ps1` does only three local things — **no cluster changes**:
1. Maps `nim-aks.local` → ingress IP in the Windows hosts file.
2. Checks the supplied public certificate's hostname and validity, then imports those same certificate bytes into Windows Trusted Root. It never acquires trust from the endpoint.
3. Restarts SQL Server (with `-RestartSql`) so it trusts the endpoint.

Add `-Test` to verify both endpoints over `https://nim-aks.local` immediately after
joining — it probes embeddings + chat with no cert-check bypass, so success proves the
hosts mapping resolves and the imported cert is trusted (no kubectl/cluster access needed).

Then deploy the SQL side with `..\Deploy-ZavaHospital.ps1`. To undo it later, run
`Remove-NimClient.ps1` (see [Cleanup](#cleanup)).

#### Permissions to run Join-NimClient.ps1

What a colleague needs to attach their own machine:

- **Local Administrator** on their machine (**required**) — `Join-NimClient.ps1`
  self-elevates (UAC) to edit the Windows hosts file, import the TLS cert into the
  Trusted Root store, and restart SQL Server. There is no way around this.
- **No SQL permission** is needed by `Join` itself (only `Deploy-ZavaHospital.ps1`
  later needs SQL sysadmin/DDL on the target instance).
- **Azure RBAC — only for ingress-IP auto-detect.** With `-Subscription`, `Join`
  runs `az aks get-credentials` + `kubectl` to read the ingress IP. This cluster
  uses **local Kubernetes accounts** (no Entra/AAD integration), so the *single*
  role required is **Azure Kubernetes Service Cluster User Role**, scoped to the
  AKS cluster. No subscription/RG Reader or Contributor, and no Kubernetes RBAC
  role. Grant it with `Grant-NimClientAccess.ps1`:
  ```powershell
  cd build\nvidianim
  .\Grant-NimClientAccess.ps1 -PrincipalId <colleague-upn-or-object-id> -Subscription <azure-subscription-guid>
  ```
- **Skip Azure entirely** — if you give the colleague the ingress IP directly, they
  run `Join-NimClient.ps1 -CertificatePath .\tls.cer -IngressIP <ip> -RestartSql -Test`
  and need **no Azure access at all** (just the authenticated public certificate,
  local admin + outbound TCP 443 to the endpoint).

### Grant a colleague access to run Join (cluster owner)

`Grant-NimClientAccess.ps1` gives another person the **minimum** Azure RBAC to run
`Join-NimClient.ps1 -Subscription ...` (ingress-IP auto-detect). It makes **no cluster
or SQL changes** — it creates exactly one role assignment: **Azure Kubernetes Service
Cluster User Role**, scoped to the `aks-nvidianim` cluster. That single role suffices
because the cluster uses **local Kubernetes accounts** (no Entra/AAD integration), so
`az aks get-credentials` returns a client-certificate kubeconfig — no Kubernetes RBAC
role and no subscription/RG Reader are needed.

Run it as the cluster owner (you must be Owner or User Access Administrator at the
cluster scope). `-PrincipalId` accepts either an object ID (GUID) or a UPN/email:

```powershell
cd build\nvidianim
.\Grant-NimClientAccess.ps1 -PrincipalId jane@contoso.com -Subscription <azure-subscription-guid>
```

The script is idempotent (skips if already assigned) and prints the exact
`Join-NimClient.ps1` command the colleague then runs from a local-admin shell. Role
propagation can take a few minutes; if her first `az aks get-credentials` returns
`AuthorizationFailed`, retry shortly or fall back to `-IngressIP <ip>`.

### Test the join flow from scratch (same machine)

To prove the **Remove → Join** cycle works end-to-end on this machine without tearing
down the cluster:

```powershell
cd build\nvidianim

# If kubectl isn't on PATH, expose the az-installed copy (needed for ingress-IP auto-detect):
$env:PATH += ";$HOME\.azure-kubectl;$HOME\.azure-kubelogin"

# 1. Remove the local client config (hosts entry + Trusted Root cert) and restart SQL:
.\Remove-NimClient.ps1 -RestartSql          # UAC prompt

# 2. Re-attach with the public certificate obtained from the cluster owner:
.\Join-NimClient.ps1 -CertificatePath .\k8s\tls.cer -RestartSql -Test
```

Each script **self-elevates** — accept the UAC prompt(s). Because `-Test` calls the
endpoints over `https://nim-aks.local` with no cert-check bypass, a passing run proves
the hosts mapping resolves *and* the freshly imported cert is trusted. If `Join` can't
auto-detect the IP (no kubectl/az context), add `-IngressIP <aks-ingress-ip>`.

For isolated certificate-bootstrap regression tests, run
`Invoke-Pester .\Join-NimClient.Tests.ps1` in PowerShell 7 with Pester installed.
These tests mock elevation and do not change the hosts file or certificate store.

## File Layout

```
build/nvidianim/
├── README.md                  # This file
├── Setup-NimOnAks.ps1         # One-shot orchestrator (chains steps 1-4) — cluster owner, run once
├── create-aks-cluster.ps1     # Step 1: AKS + GPU nodes
├── deploy-nim.ps1             # Step 2: NIM containers + ingress
├── switch-hostname.ps1        # Step 4: TLS cert + hostname (infra only, no SQL)
├── test-embedding.ps1         # Test embedding endpoint
├── test-chat.ps1              # Test chat endpoint
├── Join-NimClient.ps1         # Attach another demo machine (AKS already exists; no cluster changes)
├── Remove-NimClient.ps1       # Undo Join on this machine (for from-scratch tests; no cluster changes)
├── Grant-NimClientAccess.ps1  # Grant a colleague the minimum Azure RBAC to run Join (auto-detect)
├── cleanup.ps1                # Cluster teardown — delete resource group
└── k8s/
    ├── nim-embedding.yaml     # Deployment + Service for nv-embedqa-e5-v5
    ├── nim-chat.yaml          # Deployment + Service for llama-3.2-3b-instruct
    └── ingress.yaml           # Ingress routes with TLS for nim-aks.local
                               # (TLS cert is generated on-demand by switch-hostname.ps1
                               #  and is NOT bundled in the repo — each consumer gets a
                               #  fresh self-signed cert for CN=nim-aks.local)
```

## NIM Containers

| Container | Image | GPU | Purpose |
|-----------|-------|-----|---------|
| Embedding | `nvcr.io/nim/nvidia/nv-embedqa-e5-v5:latest` | T4 #1 | 1024-dim embeddings for vector search |
| Chat | `nvcr.io/nim/meta/llama-3.2-3b-instruct:latest` | T4 #2 | Chat completions / clinical decision support |

## Cost

- 2x Standard_NC4as_T4_v3: ~$0.53/hr each = **~$1.06/hr** for GPU nodes
- 2x Standard_DS2_v2 system nodes: ~$0.20/hr (two nodes are required so the NGINX ingress controller can schedule alongside the AKS platform add-ons)
- **Run `.\cleanup.ps1` when done** to delete the resource group and stop charges

## Chat Completion Quality and Safety

The chat model (`llama-3.2-3b-instruct`) is a 3B parameter model that fits on a single T4 GPU. For accurate responses, the system prompt in `build/sql/10_clinical_recommendation.sql` includes grounding facts so the model doesn't hallucinate. The 8B model (`llama-3.1-8b-instruct`) OOMs on T4 16GB.

For production or demo scenarios requiring content safety, jailbreak prevention, and response quality controls, consider adding **NVIDIA NeMo Guardrails**:

- **What it does**: Orchestrates AI guardrails for topic control, PII detection, RAG grounding, jailbreak prevention, and content safety with low latency
- **How it works**: Screens both user inputs and model outputs based on customizable policies, blocking or filtering responses that violate rules
- **Integration**: Works as a microservice alongside NIM containers — same AKS cluster, same K8s patterns
- **Resources**:
  - [NeMo Guardrails Developer Page](https://developer.nvidia.com/nemo-guardrails)
  - [Documentation](https://docs.nvidia.com/nemo/guardrails/latest/index.html)
  - [GitHub (open source toolkit)](https://github.com/NVIDIA-NeMo/Guardrails)
  - [NeMo Guardrails Microservice on NGC](https://catalog.ngc.nvidia.com/orgs/nvidia/teams/nemo-microservices/containers/guardrails)
  - [Parallel Rails Tutorial](https://github.com/NVIDIA/GenerativeAIExamples/blob/main/nemo/NeMo-Guardrails/Parallel_Rails_Tutorial.ipynb)

## Cleanup

**Cluster (server) — run once:**
```powershell
.\cleanup.ps1                  # Deletes rg-nvidianim-westus2 (prompts for confirmation)
```

**Client (each demo machine that ran Join-NimClient.ps1):**
```powershell
.\Remove-NimClient.ps1 -RestartSql   # Removes the hosts entry + Trusted Root cert (no cluster changes)
```

For a full **from-scratch test**: run `Remove-NimClient.ps1` on every demo machine,
then `cleanup.ps1` for the cluster — then rebuild with `Setup-NimOnAks.ps1` and
`Join-NimClient.ps1`.

Also remove SQL objects if desired:
```sql
DROP EXTERNAL MODEL NIMEmbeddingModel;
```
