<#
.SYNOPSIS
    Undo Join-NimClient.ps1 on this machine — remove the local NIM client config
    so you can test the join flow from scratch. Makes NO cluster changes.

.DESCRIPTION
    Reverses the three local changes Join-NimClient.ps1 makes:
      1. Removes the hosts-file mapping for the alias (nim-aks.local).
      2. Removes the cluster TLS certificate(s) (CN=<Hostname>) from the Windows
         Trusted Root store (Cert:\LocalMachine\Root).
      3. Optionally restarts SQL Server so it drops the now-removed trust.

    It does NOT touch the AKS cluster, kubectl context, or any Azure resource —
    use cleanup.ps1 for the cluster/resource-group teardown. All elevated actions
    run in a single UAC prompt.

    Pairs with: Join-NimClient.ps1 (client)  /  cleanup.ps1 (cluster).

.PARAMETER Hostname
    Alias to unmap and whose cert (CN=<Hostname>) to remove from Trusted Root.
    Default: nim-aks.local.

.PARAMETER RestartSql
    Restart SQL Server after removing the cert. If omitted, a reminder is printed.

.PARAMETER SqlServiceName
    SQL Server Windows service to restart when -RestartSql is used.
    Default: MSSQLSERVER.

.EXAMPLE
    .\Remove-NimClient.ps1 -RestartSql

.EXAMPLE
    .\Remove-NimClient.ps1 -Hostname nim-aks.local
#>
[CmdletBinding()]
param(
    [string]$Hostname       = 'nim-aks.local',
    [switch]$RestartSql,
    [string]$SqlServiceName = 'MSSQLSERVER'
)

$ErrorActionPreference = 'Stop'

Write-Host "=== Remove NIM client — ZavaHospital ===" -ForegroundColor Cyan
Write-Host "Hostname: $Hostname"
Write-Host "(No cluster changes — use cleanup.ps1 to delete the AKS cluster.)" -ForegroundColor DarkGray
Write-Host ""

$hostsEsc = [regex]::Escape($Hostname)

# All teardown actions require admin — batch them into one elevated block so the
# user sees a single UAC prompt.
$elevated = @"
`$ErrorActionPreference = 'Stop'

# 1. Remove hosts-file mapping for the alias
`$hostsPath = 'C:\Windows\System32\drivers\etc\hosts'
`$before = Get-Content `$hostsPath
`$after  = `$before | Where-Object { `$_ -notmatch '$hostsEsc' }
if (`$after.Count -ne `$before.Count) {
    Set-Content -Path `$hostsPath -Value `$after
    Write-Host "  Removed hosts entry for $Hostname"
} else {
    Write-Host "  No hosts entry for $Hostname (already clean)"
}

# 2. Remove cluster TLS cert(s) from Trusted Root
`$certs = Get-ChildItem Cert:\LocalMachine\Root | Where-Object { `$_.Subject -eq 'CN=$Hostname' }
if (`$certs) {
    `$certs | Remove-Item -Force
    Write-Host "  Removed `$(`$certs.Count) certificate(s) CN=$Hostname from Trusted Root"
} else {
    Write-Host "  No CN=$Hostname certificate in Trusted Root (already clean)"
}
"@

if ($RestartSql) {
    $elevated += @"

# 3. Restart SQL Server so it drops the removed trust
Restart-Service '$SqlServiceName' -Force
Write-Host "  Restarted SQL Server ($SqlServiceName)"
"@
}

Write-Host "Removing local NIM client config (elevation required) ..." -ForegroundColor Yellow
Start-Process powershell -Verb RunAs -ArgumentList "-Command", $elevated -Wait
Write-Host "  Done." -ForegroundColor Green

if (-not $RestartSql) {
    Write-Host ""
    Write-Host "Reminder: restart SQL Server so it drops the removed trust:" -ForegroundColor Cyan
    Write-Host "  Restart-Service '$SqlServiceName' -Force   (elevated)  — or re-run with -RestartSql"
}

Write-Host ""
Write-Host "=== NIM client config removed on this machine ===" -ForegroundColor Green
Write-Host "Re-attach any time with: .\Join-NimClient.ps1 -CertificatePath .\tls.cer" -ForegroundColor Cyan
