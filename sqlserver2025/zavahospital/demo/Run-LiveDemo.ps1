<#
.SYNOPSIS
    Runs the two ZavaHospital demo scripts that are meant to EXECUTE LIVE on stage.

.DESCRIPTION
    The demo/ folder is a teaching-ordered view of what build/ already deployed.
    Only two demo scripts actually run — they EXEC procedures the build scripts
    created; they do NOT create objects:

        demo/03_call_clinical_recommendation.sql -> EXEC clinical.usp_clinical_recommendation
        demo/05_call_search_doctor_notes.sql     -> EXEC clinical.usp_search_doctor_notes

    The other demo scripts are narration-only or CREATE OR ALTER teaching copies
    of already-deployed objects (demo/01, 02, 04) and must NOT be executed —
    running 02/04 would overwrite the deployed proc / index. This runner
    deliberately skips them.

    Prerequisites (same as the deploy): SQL Server 2025 up, the zavahospital
    database deployed (build/ scripts 01-15), and NVIDIA NIM on AKS reachable —
    script 03 makes a live llama-3.2-3b chat call through the NIM ingress, so
    nim-aks.local must resolve and the TLS cert must be trusted by SQL.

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
    @{ File = '03_call_clinical_recommendation.sql'; What = 'RAG clinical recommendation via NIM chat (~10-60s)' }
    @{ File = '05_call_search_doctor_notes.sql';     What = 'Vector search over doctor notes (~sub-second)' }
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
    & sqlcmd -S $Server -d zavahospital -E -I -b -f 65001 -i $path
    $sw.Stop()

    if ($LASTEXITCODE -ne 0) {
        throw "sqlcmd failed on $($step.File) (exit code $LASTEXITCODE)."
    }
    Write-Host ("        done in {0:N1}s" -f $sw.Elapsed.TotalSeconds) -ForegroundColor Green
    Write-Host ""
}

Write-Host "Live demo scripts completed." -ForegroundColor Green
