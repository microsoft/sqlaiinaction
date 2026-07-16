<#
.SYNOPSIS
    One-shot orchestrator for standing up NVIDIA NIM on AKS for the ZavaHospital
    demo. Chains the individual step scripts in order and waits for the NIM pods
    to become ready before switching to the local hostname.

.DESCRIPTION
    Thin wrapper that calls the existing scripts in this folder:
      1. create-aks-cluster.ps1  — AKS cluster + T4 GPU node pool (skippable)
      2. deploy-nim.ps1          — NIM embedding + chat containers + ingress
      3. kubectl rollout status  — wait for both NIM deployments to be Ready
                                   (replaces the manual `kubectl get pods -w` wait;
                                    the first-start model download takes 5-10 min)
      4. switch-hostname.ps1     — TLS cert + hosts file + Windows Trusted Root,
                                   pinning the fixed alias nim-aks.local

    It runs NO SQL and does not touch build/sql/*. After this completes, deploy
    the SQL side separately with ../Deploy-ZavaHospital.ps1 — the build scripts
    own the endpoint URL (nim-aks.local).

.PARAMETER Subscription
    Azure subscription GUID passed to create-aks-cluster.ps1. Required unless
    -SkipClusterCreate is used.

.PARAMETER NgcApiKey
    NGC API key used by deploy-nim.ps1 to pull NIM images from nvcr.io and run
    the containers. Defaults to $env:NGC_API_KEY.

.PARAMETER Hostname
    Stable local alias to pin the NIM endpoint to. Default: nim-aks.local.

.PARAMETER ResourceGroup
    AKS resource group. Default: rg-nvidianim-westus2.

.PARAMETER Location
    Azure region. Default: westus2.

.PARAMETER ClusterName
    AKS cluster name. Default: aks-nvidianim.

.PARAMETER ReadyTimeoutMinutes
    How long to wait for each NIM deployment to become Ready. Default: 20.

.PARAMETER SkipClusterCreate
    Skip step 1 (reuse an existing AKS cluster + kubectl context).

.PARAMETER Test
    After switching hostname, run test-embedding.ps1 and test-chat.ps1.

.EXAMPLE
    $env:NGC_API_KEY = 'nvapi-...'
    ./Setup-NimOnAks.ps1 -Subscription '00000000-0000-0000-0000-000000000000'

.EXAMPLE
    ./Setup-NimOnAks.ps1 -SkipClusterCreate -Test
    Redeploys NIM onto an existing cluster and verifies both endpoints.
#>
[CmdletBinding()]
param(
    [string]$Subscription,
    [string]$NgcApiKey = $env:NGC_API_KEY,
    [string]$Hostname = 'nim-aks.local',
    [string]$ResourceGroup = 'rg-nvidianim-westus2',
    [string]$Location = 'westus2',
    [string]$ClusterName = 'aks-nvidianim',
    [int]$ReadyTimeoutMinutes = 20,
    [switch]$SkipClusterCreate,
    [switch]$Test
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# Ensure the az-installed kubectl is reachable for the rollout-status wait
$env:PATH += ";$HOME\.azure-kubectl;$HOME\.azure-kubelogin"

# --- Preconditions -----------------------------------------------------------
if (-not $SkipClusterCreate -and -not $Subscription) {
    throw "-Subscription is required (create-aks-cluster.ps1 needs it). Pass -SkipClusterCreate to reuse an existing cluster."
}
if (-not $NgcApiKey) {
    throw "NGC_API_KEY not set. Get one from https://org.ngc.nvidia.com/ and set `$env:NGC_API_KEY, or pass -NgcApiKey."
}

Write-Host "=== Setup NIM on AKS — ZavaHospital ===" -ForegroundColor Cyan
Write-Host "Hostname:  $Hostname"
Write-Host "Cluster:   $ClusterName ($ResourceGroup / $Location)"
Write-Host ""

# --- 1. Create AKS cluster ---------------------------------------------------
if ($SkipClusterCreate) {
    Write-Host "[1/4] Skipping AKS cluster creation (-SkipClusterCreate)." -ForegroundColor DarkGray
} else {
    Write-Host "[1/4] Creating AKS cluster + GPU nodes ..." -ForegroundColor Yellow
    & (Join-Path $scriptDir 'create-aks-cluster.ps1') `
        -Subscription $Subscription -ResourceGroup $ResourceGroup `
        -Location $Location -ClusterName $ClusterName
}

# --- 2. Deploy NIM containers ------------------------------------------------
Write-Host "[2/4] Deploying NIM containers + ingress ..." -ForegroundColor Yellow
& (Join-Path $scriptDir 'deploy-nim.ps1') -NgcApiKey $NgcApiKey

# --- 3. Wait for both NIM deployments to be Ready ----------------------------
Write-Host "[3/4] Waiting for NIM pods to become Ready (model download 5-10 min) ..." -ForegroundColor Yellow
$timeoutSec = $ReadyTimeoutMinutes * 60
foreach ($dep in @('nim-embedding', 'nim-chat')) {
    Write-Host "  rollout status deployment/$dep (timeout ${ReadyTimeoutMinutes}m) ..." -ForegroundColor DarkGray
    kubectl rollout status "deployment/$dep" --timeout="${timeoutSec}s"
    if ($LASTEXITCODE -ne 0) {
        throw "Deployment '$dep' did not become Ready within $ReadyTimeoutMinutes minutes. Check: kubectl get pods -o wide"
    }
}
Write-Host "  Both NIM deployments Ready." -ForegroundColor Green

# --- 4. Switch to the stable local hostname ----------------------------------
Write-Host "[4/4] Switching to hostname $Hostname (TLS cert + hosts + Trusted Root) ..." -ForegroundColor Yellow
& (Join-Path $scriptDir 'switch-hostname.ps1') -NewHostname $Hostname

# --- Optional endpoint tests -------------------------------------------------
if ($Test) {
    Write-Host ""
    Write-Host "Testing endpoints ..." -ForegroundColor Cyan
    & (Join-Path $scriptDir 'test-embedding.ps1') -Hostname $Hostname
    & (Join-Path $scriptDir 'test-chat.ps1')      -Hostname $Hostname
}

Write-Host ""
Write-Host "=== NIM on AKS ready at https://$Hostname ===" -ForegroundColor Green
Write-Host "Next: deploy the SQL side  ->  ..\Deploy-ZavaHospital.ps1" -ForegroundColor Cyan
