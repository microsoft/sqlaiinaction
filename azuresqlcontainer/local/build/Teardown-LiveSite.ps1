# Teardown-LiveSite.ps1
# Full teardown of the SQL and AI for Developers in Action local stack so the environment can be
# re-created from scratch in a different workspace.
#
# Removes (in order):
#   1. Aspire AppHost dotnet process (apphost.cs)
#   2. DCP-managed dab-* containers
#   3. The azsql-zavalivesite SQL container (Caddy + Ollama run inside it,
#      so they go with it)
#
# Optional:
#   -RemoveImage     also `docker rmi` the SQL image
#   -PruneVolumes    also `docker volume prune -f` (no demo data lives in
#                    volumes today, but harmless if you want a clean slate)

[CmdletBinding()]
param(
    [string]$ContainerName = 'azsql-zavalivesite',
    [switch]$RemoveImage,
    [switch]$PruneVolumes
)

$ErrorActionPreference = 'Continue'

# 1. Kill AppHost (best effort) + dab-* containers via Stop-LiveSite
$stopScript = Join-Path $PSScriptRoot '..\demo\Stop-LiveSite.ps1'
if (Test-Path $stopScript) {
    Write-Host "[Teardown] Running Stop-LiveSite.ps1" -ForegroundColor Cyan
    & $stopScript
}
else {
    Write-Host "[Teardown] Stop-LiveSite.ps1 not found, killing AppHost inline" -ForegroundColor Yellow
    $apphost = Get-CimInstance Win32_Process -Filter "Name='dotnet.exe'" |
        Where-Object { $_.CommandLine -match 'apphost\.cs' }
    foreach ($p in $apphost) {
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    }
    docker ps -a --filter 'name=^dab-' --format '{{.Names}}' | ForEach-Object {
        docker rm -f $_ | Out-Null
    }
}

# 2. Remove the SQL container (Ollama + Caddy live inside it) via the single
#    container-removal script, so that logic lives in exactly one place.
$removeScript = Join-Path $PSScriptRoot 'container\Remove-AzureSqlContainer.ps1'
if (Test-Path $removeScript) {
    Write-Host "[Teardown] Running Remove-AzureSqlContainer.ps1" -ForegroundColor Cyan
    & $removeScript -ContainerName $ContainerName -RemoveImage:$RemoveImage -PruneVolumes:$PruneVolumes
}
else {
    Write-Host "[Teardown] Remove-AzureSqlContainer.ps1 not found, removing container inline" -ForegroundColor Yellow
    docker rm -f $ContainerName 2>$null | Out-Null
}

Write-Host "`n[Teardown] Done. Remaining SQL and AI for Developers in Action-related docker resources:" -ForegroundColor Green
$leftovers = @(docker ps -a --format 'table {{.Names}}\t{{.Status}}' |
    Where-Object { $_ -match 'NAMES|azsql-zavalivesite|^dab-' })

$rows = @($leftovers | Where-Object { $_ -notmatch '^\s*NAMES\s+' })
if ($rows.Count -gt 0) {
    $leftovers | ForEach-Object { Write-Host "  $_" }
}
else {
    Write-Host "  (none)" -ForegroundColor DarkGray
}
