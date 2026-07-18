<#
.SYNOPSIS
    Pre-stage deployment for SQL and AI for Developers in Action demo against the Azure SQL container.

.DESCRIPTION
    Deploys 00 -> 04 against localhost,14330 as sa so the zavalivesitedb database
    is ready for the on-stage scripts (05 -> 07). Everything connects as sa —
    there is no separate login to create. On the Azure SQL Database engine sa is
    the server admin, and it does not support creating a sysadmin login the way
    box SQL Server does.

    Idempotent: 00_setup.sql drops + recreates zavalivesitedb each run.

.PARAMETER Server
    Server to connect to. Default: localhost,14330

.PARAMETER SaPassword
    Password for sa (the only login used).
    Default: value of $env:SQLAI_SA_PASSWORD. Required.

.PARAMETER IncludeOnStage
    Also run 05 -> 07 (the on-stage scripts). Default: false. The demo flow
    expects 05 -> 07 to be run live in VS Code, not pre-staged.

.EXAMPLE
    $env:SQLAI_SA_PASSWORD = '<sa pwd>'
    .\deploy-prestage.ps1
    # Deploys 00 -> 04 as sa.
#>
[CmdletBinding()]
param(
    [string]$Server = 'localhost,14330',
    [string]$SaPassword = $env:SQLAI_SA_PASSWORD,
    [switch]$IncludeOnStage
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrEmpty($SaPassword)) {
    throw 'SaPassword required. Pass -SaPassword or set $env:SQLAI_SA_PASSWORD.'
}

$sqlDir = Join-Path $PSScriptRoot 'sqlscripts'              # build/ deploy scripts (00-04, bootstrap)
$demoSqlDir = Join-Path $PSScriptRoot '..\demo\sqlscripts'  # on-stage scripts (05-07) live with the demo set
if (-not (Test-Path $sqlDir)) {
    throw "SQL scripts directory not found: $sqlDir"
}

function Invoke-SqlScript {
    param(
        [Parameter(Mandatory)] [string]$Path,
        [Parameter(Mandatory)] [string]$User,
        [Parameter(Mandatory)] [string]$Password,
        [string]$Database = 'master'
    )
    if (-not (Test-Path $Path)) { throw "Script not found: $Path" }
    $name = Split-Path $Path -Leaf
    Write-Host ""
    Write-Host "=== [$User] $name ===" -ForegroundColor Cyan
    $sw = [System.Diagnostics.Stopwatch]::StartNew()

    # Each script carries its own SET preamble (top of file). -b sets ERRORLEVEL
    # on SQL error; -x disables sqlcmd $() so literal corpus tokens pass through.
    & sqlcmd -S $Server -d $Database -U $User -P $Password -C -b -x -i $Path | Out-Host
    $code = $LASTEXITCODE
    $sw.Stop()

    if ($code -ne 0) {
        throw "FAILED: $name (exit $code) after $([int]$sw.Elapsed.TotalSeconds)s"
    }
    Write-Host "    OK ($([int]$sw.Elapsed.TotalSeconds)s)" -ForegroundColor Green
}

# --- Deploy the pre-stage scripts as sa ---
Write-Host ""
Write-Host "Deploying 00 -> 04 as sa" -ForegroundColor Yellow

$prestage = @(
    '00_setup.sql',
    '01_schema.sql',
    '02_seed_corpus.sql',
    '02c_scale_corpus_multitenant.sql',   # clone to ~150k rows across 6 tenants + rebuild DiskANN
    '03_vector_indexes.sql',
    '03b_runbook_chunks.sql',             # chunk runbooks + embed + DiskANN on RunbookChunk
    '04a_proc_generate_mitigation.sql',
    '04b_diagnostic_procs.sql'
)

# 00_setup.sql runs against master (it CREATEs zavalivesitedb). The rest run against zavalivesitedb.
foreach ($script in $prestage) {
    $db = if ($script -eq '00_setup.sql') { 'master' } else { 'zavalivesitedb' }
    Invoke-SqlScript -Path (Join-Path $sqlDir $script) `
                     -User 'sa' -Password $SaPassword -Database $db
}

# --- Step 3 (optional): on-stage scripts ---
if ($IncludeOnStage) {
    Write-Host ""
    Write-Host "Deploying 05 -> 07 as sa (-IncludeOnStage)" -ForegroundColor Yellow
    $onstage = @(
        '05_create_incident.sql',
        '06_hybrid_search.sql',
        '07_log_timeline.sql'
    )
    foreach ($script in $onstage) {
        Invoke-SqlScript -Path (Join-Path $demoSqlDir $script) `
                         -User 'sa' -Password $SaPassword -Database 'zavalivesitedb'
    }
}

Write-Host ""
Write-Host "Pre-stage deployment complete." -ForegroundColor Green
Write-Host "Connection going forward: $Server / sa / <password from `$env:SQLAI_SA_PASSWORD> / TrustServerCertificate=Yes" -ForegroundColor Gray
