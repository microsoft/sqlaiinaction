<#
.SYNOPSIS
    Attach an additional demo machine to an ALREADY-RUNNING NVIDIA NIM on AKS
    deployment for ZavaHospital — without changing the cluster.

.DESCRIPTION
    Use this when the AKS cluster + NIM containers already exist (stood up by
    Setup-NimOnAks.ps1 on another machine) and you just need THIS computer's SQL
    Server to reach them. It does only three local things:

      1. Resolve the AKS ingress IP (either -IngressIP, or auto-detected via
         kubectl / `az aks get-credentials` using -Subscription/-ResourceGroup/
         -ClusterName).
      2. Map the fixed alias (nim-aks.local) to that IP in the Windows hosts file.
      3. Live-pull the cluster's existing TLS certificate from the endpoint and
         import it into the Windows Trusted Root store, so SQL Server trusts the
         HTTPS endpoint. Optionally restart SQL.

    It makes NO changes to the AKS cluster: no cert regeneration, no NIM redeploy,
    no ingress edit, no k8s secret changes. Unlike Setup-NimOnAks.ps1 /
    switch-hostname.ps1, it never touches the server side.

    It runs NO SQL and does not touch build/sql/*. After this completes, deploy
    the SQL side with ..\Deploy-ZavaHospital.ps1.

.PARAMETER Hostname
    Stable local alias the NIM endpoint is pinned to (matches the cert CN and the
    URL baked into build/sql/05_ai_model.sql). Default: nim-aks.local.

.PARAMETER IngressIP
    AKS ingress public IP. If omitted, it is auto-detected via kubectl (falling
    back to `az aks get-credentials` with the Azure params below).

.PARAMETER RestartSql
    Restart SQL Server after importing the cert so it reloads the Trusted Root
    store. If omitted, a reminder is printed instead.

.PARAMETER SqlServiceName
    SQL Server Windows service to restart when -RestartSql is used.
    Default: MSSQLSERVER.

.PARAMETER Test
    After joining, verify the endpoint over https://<Hostname> (embeddings + chat)
    with no cert-check bypass. Success confirms the hosts-file mapping resolves and
    the imported cert is trusted — i.e. exactly what this script configured.

.PARAMETER Subscription
    Azure subscription GUID — only used for the ingress-IP auto-detect fallback
    (`az aks get-credentials`). Not needed if -IngressIP is supplied.

.PARAMETER ResourceGroup
    AKS resource group for the auto-detect fallback. Default: rg-nvidianim-westus2.

.PARAMETER ClusterName
    AKS cluster name for the auto-detect fallback. Default: aks-nvidianim.

.EXAMPLE
    # Attach this machine — carry nothing over. Finds the ingress IP (kubectl / az)
    # and live-pulls the served cert straight from the endpoint:
    .\Join-NimClient.ps1 -Subscription 00000000-0000-0000-0000-000000000000 -RestartSql -Test

.EXAMPLE
    # Same flow, but this machine has no kubectl/az context — pass the IP (a value,
    # not a file); the cert is still live-pulled from the endpoint:
    .\Join-NimClient.ps1 -IngressIP 4.155.10.20 -RestartSql -Test
#>
[CmdletBinding()]
param(
    [string]$Hostname       = 'nim-aks.local',
    [string]$IngressIP,
    [switch]$RestartSql,
    [string]$SqlServiceName = 'MSSQLSERVER',
    [switch]$Test,
    [string]$Subscription,
    [string]$ResourceGroup  = 'rg-nvidianim-westus2',
    [string]$ClusterName    = 'aks-nvidianim'
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

Write-Host "=== Join NIM client — ZavaHospital ===" -ForegroundColor Cyan
Write-Host "Hostname: $Hostname"
Write-Host ""

# ============================================================
# 1. Resolve ingress IP (no cluster changes)
# ============================================================
Write-Host "[1/3] Resolving AKS ingress IP ..." -ForegroundColor Yellow

if (-not $IngressIP) {
    # Make the az-installed kubectl reachable
    $env:PATH += ";$HOME\.azure-kubectl;$HOME\.azure-kubelogin"

    $IngressIP = kubectl get ingress nim-ingress -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>$null

    if (-not $IngressIP) {
        # Fall back to fetching cluster credentials, then re-query
        if (-not $Subscription) {
            throw "Could not detect ingress IP via kubectl. Pass -IngressIP, or pass -Subscription (with -ResourceGroup/-ClusterName) so credentials can be fetched."
        }
        Write-Host "  kubectl has no context — fetching credentials for $ClusterName ..." -ForegroundColor DarkGray
        & az account set --subscription $Subscription
        if ($LASTEXITCODE -ne 0) { throw "az account set failed (subscription $Subscription)." }
        & az aks get-credentials --resource-group $ResourceGroup --name $ClusterName --overwrite-existing
        if ($LASTEXITCODE -ne 0) { throw "az aks get-credentials failed for $ResourceGroup/$ClusterName." }

        $IngressIP = kubectl get ingress nim-ingress -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>$null
    }

    if (-not $IngressIP) {
        throw "Could not resolve ingress IP. Pass -IngressIP explicitly (read it on the cluster machine with: kubectl get ingress nim-ingress)."
    }
    Write-Host "  Auto-detected ingress IP: $IngressIP" -ForegroundColor Green
} else {
    Write-Host "  Using provided ingress IP: $IngressIP" -ForegroundColor Green
}

# ============================================================
# 2. Add hosts file entry (elevated; skipped if already present)
# ============================================================
Write-Host "[2/3] Mapping $Hostname -> $IngressIP in the hosts file ..." -ForegroundColor Yellow

$entry = "$IngressIP  $Hostname"
$hostsCmd = @"
if (-not (Select-String -Path 'C:\Windows\System32\drivers\etc\hosts' -Pattern '$([regex]::Escape($Hostname))' -Quiet)) {
    Add-Content -Path 'C:\Windows\System32\drivers\etc\hosts' -Value '$entry'
}
"@
Start-Process powershell -Verb RunAs -ArgumentList "-Command", $hostsCmd -Wait
Write-Host "  hosts entry ensured: $entry" -ForegroundColor Green

# ============================================================
# 3. Live-pull + import the cluster TLS cert into Trusted Root
# ============================================================
Write-Host "[3/3] Importing the endpoint TLS certificate into Windows Trusted Root ..." -ForegroundColor Yellow

# Pull the served certificate straight from the endpoint via openssl s_client.
# Nothing is carried from any other machine — this works on a brand-new laptop.
Write-Host "  Pulling the served cert from ${IngressIP}:443 ..." -ForegroundColor DarkGray

$openssl = Get-Command openssl -ErrorAction SilentlyContinue
if (-not $openssl) {
    $openssl = Get-ChildItem "C:\Program Files\Git" -Recurse -Filter "openssl.exe" -ErrorAction SilentlyContinue |
               Where-Object { $_.FullName -like '*\usr\bin\*' } | Select-Object -First 1
    if ($openssl) { $openssl = $openssl.FullName } else {
        throw "openssl not found. Install Git for Windows or add openssl to PATH."
    }
} else {
    $openssl = $openssl.Source
}

$sClientOut = "Q`n" | & $openssl s_client -connect "${IngressIP}:443" -servername $Hostname 2>$null
$sClientText = $sClientOut -join "`n"
$match = [regex]::Match($sClientText, '(?s)-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----')
if (-not $match.Success) {
    throw "Could not read a certificate from ${IngressIP}:443. Check the endpoint is reachable."
}

$certFile = Join-Path $env:TEMP "nim-$Hostname.cer"
Set-Content -Path $certFile -Value $match.Value -Encoding Ascii
Write-Host "  Live-pulled cert saved to: $certFile" -ForegroundColor DarkGray

# Trusted Root store requires admin — use elevated PowerShell
Start-Process powershell -Verb RunAs -ArgumentList "-Command", "Import-Certificate -FilePath '$certFile' -CertStoreLocation 'Cert:\LocalMachine\Root'" -Wait
Write-Host "  Certificate imported to Cert:\LocalMachine\Root" -ForegroundColor Green

# ============================================================
# Optional: restart SQL so it reloads the Trusted Root store
# ============================================================
if ($RestartSql) {
    Write-Host ""
    Write-Host "Restarting SQL Server service '$SqlServiceName' ..." -ForegroundColor Yellow
    Start-Process powershell -Verb RunAs -ArgumentList "-Command", "Restart-Service '$SqlServiceName' -Force" -Wait
    Write-Host "  SQL Server restarted." -ForegroundColor Green
} else {
    Write-Host ""
    Write-Host "Reminder: restart SQL Server so it trusts the new cert:" -ForegroundColor Cyan
    Write-Host "  Restart-Service '$SqlServiceName' -Force   (elevated)  — or re-run with -RestartSql"
}

# ============================================================
# Optional: verify the endpoint over HTTPS by hostname
# ============================================================
if ($Test) {
    Write-Host ""
    Write-Host "Verifying https://$Hostname (proves hosts mapping + trusted cert) ..." -ForegroundColor Cyan
    try { & (Join-Path $scriptDir 'test-embedding.ps1') -Hostname $Hostname } catch { Write-Warning "  Embeddings test FAILED: $($_.Exception.Message)" }
    try { & (Join-Path $scriptDir 'test-chat.ps1')      -Hostname $Hostname } catch { Write-Warning "  Chat test FAILED: $($_.Exception.Message)" }
}

# ============================================================
# Done
# ============================================================
Write-Host ""
Write-Host "=== Client joined: https://$Hostname -> $IngressIP ===" -ForegroundColor Green
Write-Host "No cluster changes were made." -ForegroundColor DarkGray
Write-Host "Next: deploy the SQL side  ->  ..\Deploy-ZavaHospital.ps1" -ForegroundColor Cyan
