<#
.SYNOPSIS
    Tear down the ZavaClinIQ Foundry Local + Caddy environment for a clean re-run.

.DESCRIPTION
    Reverses everything build\Setup-FoundryLocal.ps1 does, so the setup can
    run from a known-clean state. All steps are best-effort and idempotent:

      1. Stops the Caddy reverse proxy.
      2. Unloads the embedding + chat models from the daemon.
      3. Removes cached models (all, or just the two demo models with -KeepOtherModels).
      4. Resets the pinned daemon port config back to default (auto).
      5. Stops the Foundry Local daemon LAST and verifies no daemon is left running.

    The daemon stop is last on purpose: unload / cache remove / config commands
    each auto-start the daemon to service the request, so stopping earlier would
    leave a stray daemon on a random port.

    The Foundry Local CLI and Caddy binaries are NOT uninstalled.

.PARAMETER EmbeddingModel
    Embedding model alias to unload. Default 'qwen3-embedding-0.6b'.

.PARAMETER ChatModel
    Chat model alias to unload. Default 'phi-4'.

.PARAMETER CaddyfilePath
    Path to the Caddyfile (used to locate the caddy binary next to the repo). Default: build\Caddyfile.

.PARAMETER KeepOtherModels
    Remove only the two demo models from cache instead of clearing the whole cache.

.PARAMETER SkipCaddy
    Do not stop Caddy.

.EXAMPLE
    .\Teardown-FoundryLocal.ps1

.EXAMPLE
    .\Teardown-FoundryLocal.ps1 -KeepOtherModels
#>
[CmdletBinding()]
param(
    [string] $EmbeddingModel = 'qwen3-embedding-0.6b',
    [string] $ChatModel      = 'phi-4',
    [string] $CaddyfilePath  = (Join-Path $PSScriptRoot 'Caddyfile'),
    [switch] $KeepOtherModels,
    [switch] $SkipCaddy
)

# Teardown is best-effort: keep going even if a step reports nothing to do.
$ErrorActionPreference = 'Continue'

# The Foundry CLI prints UTF-8 status glyphs (● / ■ / ▲). Decode native command
# output as UTF-8 so they render correctly instead of mojibake (ΓùÅ, Γûá, ...).
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new()

function Write-Step { param([string]$Message) Write-Host "`n=== $Message ===" -ForegroundColor Cyan }

# --------------------------------------------------------------------------
# 1. Stop Caddy
# --------------------------------------------------------------------------
if (-not $SkipCaddy) {
    Write-Step "Stopping Caddy"
    # The Caddyfile sets 'admin off', so 'caddy stop' (admin API on :2019) can't
    # work. Stop the caddy process(es) directly.
    $caddyProcs = Get-Process caddy -ErrorAction SilentlyContinue
    if ($caddyProcs) {
        $caddyProcs | Stop-Process -Force -ErrorAction SilentlyContinue
        # Force-kill is async and Caddy's HTTP/3 UDP listeners take a moment to
        # release, so poll (bounded) for the process to actually disappear.
        $gone = $false
        foreach ($i in 1..20) {
            if (-not (Get-Process caddy -ErrorAction SilentlyContinue)) { $gone = $true; break }
            Start-Sleep -Milliseconds 300
        }
        if ($gone) { Write-Host "Caddy stopped." -ForegroundColor Green }
        else       { Write-Host "WARNING: a caddy process is still running." -ForegroundColor Red }
    } else {
        Write-Host "Caddy not running." -ForegroundColor Green
    }
}

if (-not (Get-Command foundry -ErrorAction SilentlyContinue)) {
    Write-Host "`nFoundry Local CLI not found; nothing more to tear down." -ForegroundColor Yellow
    return
}

# --------------------------------------------------------------------------
# 2. Unload models from the daemon
# --------------------------------------------------------------------------
foreach ($model in @($EmbeddingModel, $ChatModel)) {
    Write-Step "Unloading model: $model"
    foundry model unload $model 2>&1 | Out-Host
}

# --------------------------------------------------------------------------
# 3. Remove cached models
# --------------------------------------------------------------------------
if ($KeepOtherModels) {
    foreach ($model in @($EmbeddingModel, $ChatModel)) {
        Write-Step "Removing cached model: $model"
        foundry cache remove $model --force 2>&1 | Out-Host
    }
} else {
    Write-Step "Clearing model cache"
    foundry cache remove --force 2>&1 | Out-Host
}

# --------------------------------------------------------------------------
# 4. Reset the pinned daemon port back to default (auto)
# --------------------------------------------------------------------------
Write-Step "Resetting daemon port config"
foundry config reset port --force 2>&1 | Out-Host

# --------------------------------------------------------------------------
# 5. Stop the daemon LAST, then confirm nothing is left running.
#    unload / cache remove / config all auto-start the daemon to service the
#    request, so the stop has to come after every one of them.
# --------------------------------------------------------------------------
Write-Step "Stopping Foundry daemon"
foundry server stop 2>&1 | Out-Host

$daemon = Get-Process foundrylocald -ErrorAction SilentlyContinue
if ($daemon) {
    $daemon | Wait-Process -Timeout 10 -ErrorAction SilentlyContinue
    $daemon = Get-Process foundrylocald -ErrorAction SilentlyContinue
    if ($daemon) {
        # Measured: with no models loaded the daemon exits ~0.3s after 'server
        # stop'. After a large model (e.g. phi-4 8.8 GB on GPU) was loaded then
        # unloaded, releasing that memory can push exit past 10s. Force-stopping
        # here is expected and safe — the OS reclaims all resources on kill.
        Write-Host "Daemon still shutting down after 10s (releasing model memory); force-stopping PID $($daemon.Id)." -ForegroundColor Yellow
        $daemon | Stop-Process -Force -ErrorAction SilentlyContinue
        $daemon | Wait-Process -Timeout 5 -ErrorAction SilentlyContinue   # let the force-kill finish before verifying
    }
}

if (Get-Process foundrylocald -ErrorAction SilentlyContinue) {
    # The force-kill above is asynchronous; give a dying process a moment to
    # clear before declaring it stuck, so we don't emit a false-positive warning.
    $leftover = $null
    foreach ($i in 1..10) {
        $leftover = Get-Process foundrylocald -ErrorAction SilentlyContinue
        if (-not $leftover) { break }
        Start-Sleep -Milliseconds 300
    }
    if ($leftover) {
        Write-Host "WARNING: a foundrylocald process is still running (PID $($leftover.Id))." -ForegroundColor Red
    } else {
        Write-Host "No Foundry daemon running." -ForegroundColor Green
    }
} else {
    Write-Host "No Foundry daemon running." -ForegroundColor Green
}

Write-Step "Done"
Write-Host "Environment torn down. Run build\Setup-FoundryLocal.ps1 to rebuild from clean." -ForegroundColor Green
