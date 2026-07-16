# upgrade-nodes.ps1
# Patches the AKS node OS images to remediate host-kernel CVEs (e.g. CVE-2026-31431,
# kernel: crypto: algif_aead). Kernel fixes ship in new AKS node images, NOT in the
# NIM container manifests — containers share the host kernel, so this is the correct
# remediation. Each --node-image-only upgrade reimages nodes with the patched kernel
# and reboots them, honoring surge settings.
param(
    [string]$ResourceGroup = 'rg-nvidianim-westus2',
    [string]$ClusterName   = 'aks-nvidianim',
    [Parameter(Mandatory = $true)]
    [string]$Subscription,             # Pass your Azure subscription GUID: -Subscription <guid>
    [switch]$EnableAutoUpgrade         # Also set the node-image auto-upgrade channel for ongoing CVEs
)

$ErrorActionPreference = 'Stop'

# Helper: run az command and fail on error
function Invoke-Az {
    $output = & az @args 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Error "az command failed (exit code $LASTEXITCODE): $output"
        throw "az command failed"
    }
    return $output
}

Write-Host "=== NVIDIA NIM on AKS — Node OS Image Patch ===" -ForegroundColor Cyan
Write-Host "Resource Group: $ResourceGroup"
Write-Host "Cluster:        $ClusterName"
Write-Host ""

# Set subscription
Write-Host "Setting subscription..." -ForegroundColor Yellow
Invoke-Az account set --subscription $Subscription

# Discover node pools (don't assume names — system pool default is usually 'nodepool1')
Write-Host "Enumerating node pools..." -ForegroundColor Yellow
$poolsJson = Invoke-Az aks nodepool list --resource-group $ResourceGroup --cluster-name $ClusterName -o json
$pools = $poolsJson | ConvertFrom-Json

Write-Host ""
Write-Host "Current node pools and image versions:" -ForegroundColor Cyan
$pools | ForEach-Object {
    Write-Host ("  {0,-12} vmSize={1,-22} nodeImage={2}" -f $_.name, $_.vmSize, $_.nodeImageVersion)
}
Write-Host ""

# Patch each node pool's OS image (kernel included)
foreach ($pool in $pools) {
    Write-Host "Upgrading node image for pool '$($pool.name)' (reimage + reboot)..." -ForegroundColor Yellow
    Invoke-Az aks nodepool upgrade `
        --resource-group $ResourceGroup `
        --cluster-name $ClusterName `
        --name $pool.name `
        --node-image-only `
        -o none
    Write-Host "  Done: $($pool.name)" -ForegroundColor Green
}

# Optional: enable ongoing automatic node-image upgrades.
# NOTE: the faster 'SecurityPatch' channel is NOT supported on Azure Linux GPU VMs
# (gpupool = NC4as_T4_v3), so 'node-image' is the correct channel for this cluster.
if ($EnableAutoUpgrade) {
    Write-Host ""
    Write-Host "Enabling node-image auto-upgrade channel..." -ForegroundColor Yellow
    Invoke-Az aks update `
        --resource-group $ResourceGroup `
        --name $ClusterName `
        --auto-upgrade-channel node-image `
        -o none
    Write-Host "  Auto-upgrade channel set to 'node-image'." -ForegroundColor Green
}

# Verify: show post-upgrade node image versions + kernel
Write-Host ""
Write-Host "=== Verification ===" -ForegroundColor Green
Invoke-Az aks nodepool list --resource-group $ResourceGroup --cluster-name $ClusterName `
    --query "[].{Pool:name, NodeImage:nodeImageVersion}" -o table

if (Get-Command kubectl -ErrorAction SilentlyContinue) {
    Write-Host ""
    Write-Host "Node image versions (from kubectl):" -ForegroundColor Cyan
    kubectl get nodes -o wide
    Write-Host ""
    Write-Host "Kernel versions per node:" -ForegroundColor Cyan
    kubectl get nodes -o jsonpath="{range .items[*]}{.metadata.name}{`"`t`"}{.status.nodeInfo.kernelVersion}{`"`n`"}{end}"
} else {
    Write-Host "kubectl not found — skipping in-cluster kernel verification." -ForegroundColor Yellow
}

Write-Host ""
Write-Host "Patch complete. Confirm the kernel version reflects the CVE-2026-31431 fix." -ForegroundColor Green
