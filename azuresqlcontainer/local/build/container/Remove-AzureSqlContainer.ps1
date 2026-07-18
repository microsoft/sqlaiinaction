<#
.SYNOPSIS
    Removes the Azure SQL container so it can be redeployed clean.

.DESCRIPTION
    Single-purpose, idempotent removal of the SQL container (SQL + Caddy +
    Ollama + the demo database all live inside it, so they go with it). This is
    the one place that owns "delete the container"; Start-AzureSqlContainer.ps1
    and Teardown-LiveSite.ps1 call it so the logic lives in exactly one script.

    It touches ONLY the SQL container. It does not stop the Aspire AppHost or the
    dab-* containers — for a full stack teardown use Teardown-LiveSite.ps1
    (AppHost + dab-* via Stop-LiveSite.ps1, then this script).

    All steps are best-effort: removing a container that does not exist is a
    no-op, so this is safe to run before every clean deploy test.

.PARAMETER ContainerName
    Docker container name to remove. Default: azsql-zavalivesite.

.PARAMETER RemoveImage
    Also `docker rmi` the image the container was created from (captured before
    the container is removed).

.PARAMETER PruneVolumes
    Also `docker volume prune -f`. No demo data lives in volumes today, but this
    is here if you want a fully clean slate.

.EXAMPLE
    .\Remove-AzureSqlContainer.ps1
    Remove the azsql-zavalivesite container, then redeploy with Start-AzureSqlContainer.ps1.

.EXAMPLE
    .\Remove-AzureSqlContainer.ps1 -RemoveImage
    Also delete the SQL image so the next deploy re-pulls it.
#>
[CmdletBinding()]
param(
    [string]$ContainerName = 'azsql-zavalivesite',
    [switch]$RemoveImage,
    [switch]$PruneVolumes
)

$ErrorActionPreference = 'Continue'

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    throw "docker not found on PATH."
}

# Capture the image reference before removing the container, in case -RemoveImage is set.
$image = $null
if ($RemoveImage) {
    $image = docker inspect --format '{{.Config.Image}}' $ContainerName 2>$null
}

$existing = docker ps -a --filter "name=^/$ContainerName$" --format '{{.ID}}'
if ($existing) {
    Write-Host "[Remove] Removing container '$ContainerName' ($existing)" -ForegroundColor Yellow
    docker rm -f $ContainerName | Out-Null
}
else {
    Write-Host "[Remove] No container named '$ContainerName' to remove" -ForegroundColor DarkGray
}

if ($RemoveImage -and $image) {
    Write-Host "[Remove] Removing image '$image'" -ForegroundColor Yellow
    docker rmi $image 2>$null | Out-Null
}

if ($PruneVolumes) {
    Write-Host "[Remove] Pruning unused docker volumes" -ForegroundColor Yellow
    docker volume prune -f | Out-Null
}

Write-Host "[Remove] Done. '$ContainerName' is gone — ready for a clean deploy." -ForegroundColor Green
