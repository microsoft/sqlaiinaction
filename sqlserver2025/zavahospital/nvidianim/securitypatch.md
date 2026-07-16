# Security Patch — CVE-2026-31431

**Status:** Remediated and verified
**Date applied:** 2026-06-23
**Cluster:** `aks-nvidianim` (resource group `rg-nvidianim-westus2`, westus2)
**Applied by:** node OS image upgrade via [upgrade-nodes.ps1](upgrade-nodes.ps1)

## Vulnerability

| Field | Value |
|-------|-------|
| CVE | CVE-2026-31431 |
| Component | Linux kernel — `crypto: algif_aead` (revert to operating out-of-place) |
| Reference | [RHSA-2026:14230](https://access.redhat.com/errata/RHSA-2026:14230) |
| Fix layer | Host kernel / AKS node OS image — **not** the NIM container manifests |

Containers share the host node's kernel, so this is patched at the AKS node OS image
level. The k8s manifests (`k8s/nim-embedding.yaml`, `k8s/nim-chat.yaml`, `k8s/ingress.yaml`)
were intentionally left unchanged — they are the wrong layer for a kernel CVE.

## Patched baseline

Per internal documentation, AKS Azure Linux node image **`202605.27.0`** is the
patched version. Any node image `>= 202605.27.0` satisfies the fix.

## What was found

| Pool | vmSize | Image before | vs. baseline `202605.27.0` |
|------|--------|--------------|-----------------------------|
| `nodepool1` (system) | Standard_DS2_v2 | `202605.27.0` | already patched |
| `gpupool` (NIM GPU pods) | Standard_NC4as_T4_v3 ×2 | `202604.13.0` | **vulnerable** (April, pre-baseline) |

`gpupool` was the only exposed surface — it runs the NIM chat + embedding GPU pods and
was sitting on the April image because no auto-upgrade channel was configured.

## What was done

1. Upgraded both node pools' OS images (`az aks nodepool upgrade --node-image-only`),
   which reimages with the patched kernel and reboots the nodes.
   - `nodepool1` — standard surge upgrade.
   - `gpupool` — initially failed with `ErrCode_InsufficientVCPUQuota` (surge needed
     4 vCPU; only 2 regional vCPU quota left in westus2). Worked around by switching
     the pool to in-place upgrade and reimaging one node at a time:
     ```powershell
     az aks nodepool update  -g rg-nvidianim-westus2 --cluster-name aks-nvidianim --name gpupool --max-surge 0 --max-unavailable 1
     az aks nodepool upgrade -g rg-nvidianim-westus2 --cluster-name aks-nvidianim --name gpupool --node-image-only
     ```
2. Enabled ongoing automatic node-image upgrades so the GPU pool won't drift behind again:
   ```powershell
   az aks update -g rg-nvidianim-westus2 -n aks-nvidianim --auto-upgrade-channel node-image
   ```
   Channel set to `NodeImage`. Note: the faster `SecurityPatch` channel is **not**
   supported on Azure Linux GPU VMs, so `node-image` is the correct channel here.

## Verification

All nodes reimaged, rebooted, and `Ready` on an image `>= 202605.27.0`:

| Node | Node image | Kernel | Ready |
|------|-----------|--------|-------|
| `aks-gpupool-49737217-vmss000000` | `202606.08.1` | `6.6.139.1-1.azl3` | Ready |
| `aks-gpupool-49737217-vmss000001` | `202606.08.1` | `6.6.139.1-1.azl3` | Ready |
| `aks-nodepool1-36379927-vmss000000` | `202606.08.1` | `6.6.139.1-1.azl3` | Ready |

Both pools are on `202606.08.1` (2026-06-08), newer than the patched baseline
`202605.27.0` → **CVE-2026-31431 remediated.**

## Follow-up / caveats

- `gpupool` upgrade settings are now `maxSurge=0 / maxUnavailable=1`. Future GPU-pool
  upgrades reimage one node at a time in place (brief capacity dip) rather than surging.
  To restore surge behavior, request a westus2 vCPU quota increase, then reset with
  `az aks nodepool update --name gpupool --max-surge 1 --max-unavailable 0`.

## Re-verify command

```powershell
kubectl get nodes -o custom-columns="NODE:.metadata.name,NODEIMAGE:.metadata.labels.kubernetes\.azure\.com/node-image-version,KERNEL:.status.nodeInfo.kernelVersion,READY:.status.conditions[-1].type"
```
