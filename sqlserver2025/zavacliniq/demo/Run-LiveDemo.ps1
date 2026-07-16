<#
.SYNOPSIS
    Runs the two ZavaClinIQ demo scripts that are meant to EXECUTE LIVE on stage.

.DESCRIPTION
    The demo/ folder is a teaching-ordered view of what build/ already deployed.
    Only two demo scripts actually run — they EXEC procedures the build scripts
    created; they do NOT create objects:

        demo/04_call_vector_search.sql     -> EXEC content.SearchChunksByPrompt_Vector
        demo/06_call_ai_agent_care_plan.sql-> EXEC care.usp_ai_agent_care_plan

    The other demo scripts are narration-only or CREATE OR ALTER teaching copies
    of already-deployed procs (demo/01, 02, 03, 05) and must NOT be executed —
    running 03/05 would overwrite the deployed procs. This runner deliberately
    skips them.

    Prerequisites (same as the deploy): SQL Server 2025 up, the zavacliniq
    database deployed (build/Deploy-ZavaClinIQ.ps1), and Foundry Local + Caddy
    running (build/Setup-FoundryLocal.ps1) — script 06 makes a live Phi-4 chat
    call through Caddy, so the daemon must be reachable and the cert trusted.

    Uses `sqlcmd -I` (QUOTED_IDENTIFIER ON) and `-b` (stop on first error).

.PARAMETER Server
    SQL Server instance. Default: localhost.

.PARAMETER Pause
    Pause and wait for Enter before each script, so you can control pacing on
    stage. Off by default (runs both back to back).

.EXAMPLE
    ./Run-LiveDemo.ps1
    Runs both live scripts against localhost, back to back.

.EXAMPLE
    ./Run-LiveDemo.ps1 -Pause
    Waits for Enter before each script — useful when presenting.
#>
[CmdletBinding()]
param(
    [string]$Server = 'localhost',
    [switch]$Pause
)

$ErrorActionPreference = 'Stop'

if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue)) {
    throw "sqlcmd was not found on PATH. Install the go-sqlcmd (SqlCmd) utility first."
}

$scriptDir = $PSScriptRoot

# The ONLY demo scripts meant to execute — both EXEC already-deployed procs.
$steps = @(
    @{ File = '04_call_vector_search.sql';      What = 'Vector search -> ranked clinical evidence (~400ms)' }
    @{ File = '06_call_ai_agent_care_plan.sql'; What = 'Full RAG care plan for Art Vandelay (~60-105s)' }
)

$total = $steps.Count
for ($i = 0; $i -lt $total; $i++) {
    $step = $steps[$i]
    $path = Join-Path $scriptDir $step.File
    if (-not (Test-Path $path)) { throw "Missing demo script: $path" }

    Write-Host ("[{0}/{1}] {2}" -f ($i + 1), $total, $step.File) -ForegroundColor Cyan
    Write-Host ("        {0}" -f $step.What) -ForegroundColor DarkGray

    if ($Pause) {
        Write-Host "        Press Enter to run..." -ForegroundColor Yellow -NoNewline
        [void](Read-Host)
    }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    & sqlcmd -S $Server -d zavacliniq -E -I -b -i $path
    $sw.Stop()

    if ($LASTEXITCODE -ne 0) {
        throw "sqlcmd failed on $($step.File) (exit code $LASTEXITCODE)."
    }
    Write-Host ("        done in {0:N1}s" -f $sw.Elapsed.TotalSeconds) -ForegroundColor Green
    Write-Host ""
}

Write-Host "Live demo scripts completed." -ForegroundColor Green
