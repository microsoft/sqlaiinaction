<#
.SYNOPSIS
    Loads 1M random vectors into VectorBench tables on one or two servers.

.DESCRIPTION
    Prepares data for the vector index benchmark:
      1. Creates the VectorBench table (setup-table.sql) — WARNING: drops existing table!
      2. Populates 1M random vectors (populate-vectors.py) in parallel

    Run this BEFORE run-index-bench.ps1.
    The populate step is resumable — if interrupted, re-run with -SkipSetup to avoid
    dropping the table and losing existing rows.

.PARAMETER OldServer
    The Azure SQL server running the OLD build (before quantization improvement).

.PARAMETER OldDatabase
    The database on the old server.

.PARAMETER NewServer
    The Azure SQL server running the NEW build (with quantization improvement).

.PARAMETER NewDatabase
    The database on the new server.

.PARAMETER RowCount
    Number of vectors to insert (default: 1000000).

.PARAMETER BatchSize
    Rows per INSERT batch in populate-vectors.py (default: 10).

.PARAMETER SqlSimPath
    Path to sqlsim.exe.

.PARAMETER PythonPath
    Path to python.exe.

.PARAMETER SkipSetup
    Skip the table creation step (use when resuming a populate that was interrupted).

.PARAMETER DatabaseOnly
    Run against only one database (specify 'Old' or 'New').

.EXAMPLE
    # Full setup + populate on both servers
    .\load-data-index-bench.ps1 -OldServer old.database.windows.net -OldDatabase vectorbench -NewServer new.database.windows.net -NewDatabase vectorbench

    # Resume populate (skip table creation to preserve existing rows)
    .\load-data-index-bench.ps1 -OldServer old.database.windows.net -OldDatabase vectorbench -NewServer new.database.windows.net -NewDatabase vectorbench -SkipSetup

    # Load only one side
    .\load-data-index-bench.ps1 -NewServer new.database.windows.net -NewDatabase vectorbench -DatabaseOnly New
#>

param(
    [string]$OldServer,

    [string]$OldDatabase,

    [string]$NewServer,

    [string]$NewDatabase,

    [int]$RowCount = 1000000,

    [int]$BatchSize = 10,

    [string]$SqlSimPath = $(if ($env:SQLSIM_PATH) { $env:SQLSIM_PATH } else { 'sqlsim.exe' }),

    [string]$PythonPath = "$env:LOCALAPPDATA\Programs\Python\Python312\python.exe",

    [switch]$SkipSetup,

    [ValidateSet('Old', 'New')]
    [string]$DatabaseOnly
)

$ErrorActionPreference = "Continue"
$scriptDir = $PSScriptRoot

# Validate tools
if (-not (Test-Path $SqlSimPath)) {
    Write-Host "ERROR: sqlsim.exe not found at $SqlSimPath" -ForegroundColor Red
    exit 1
}
if (-not (Test-Path $PythonPath)) {
    Write-Host "ERROR: python.exe not found at $PythonPath" -ForegroundColor Red
    exit 1
}

# Build database list
$databases = @()
if ($OldServer -and $OldDatabase -and ($DatabaseOnly -ne 'New')) {
    $databases += @{ Server = $OldServer; Name = $OldDatabase; Label = "OLD (before)" }
}
if ($NewServer -and $NewDatabase -and ($DatabaseOnly -ne 'Old')) {
    $databases += @{ Server = $NewServer; Name = $NewDatabase; Label = "NEW (quantization)" }
}

if ($databases.Count -eq 0) {
    Write-Host "ERROR: Specify at least -OldServer/-OldDatabase or -NewServer/-NewDatabase" -ForegroundColor Red
    exit 1
}

# Header
Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Vector Index Benchmark — Data Load"         -ForegroundColor Cyan
foreach ($db in $databases) {
    Write-Host " $($db.Label): $($db.Server) / $($db.Name)" -ForegroundColor Cyan
}
Write-Host " Rows: $($RowCount.ToString('N0'))"          -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""

# ── Step 1: Create tables (sequential, fast) ──
if (-not $SkipSetup) {
    Write-Host "Acquiring Azure access token..." -ForegroundColor Yellow
    try {
        $tokenObj = Get-AzAccessToken -ResourceUrl https://database.windows.net
        $token = $tokenObj.Token | ConvertFrom-SecureString -AsPlainText
        Write-Host "  Token acquired." -ForegroundColor Green
    }
    catch {
        Write-Host "ERROR: Failed to acquire token. Run Connect-AzAccount first." -ForegroundColor Red
        exit 1
    }

    Write-Host ""
    Write-Host "[1/2] Creating VectorBench tables..." -ForegroundColor White
    Write-Host "  WARNING: This drops and recreates the table (existing data will be lost)." -ForegroundColor Yellow
    $setupFile = Join-Path $scriptDir "setup-table.sql"

    foreach ($db in $databases) {
        Write-Host "  $($db.Label): $($db.Server) / $($db.Name)" -ForegroundColor Gray
        & $SqlSimPath -S $db.Server -d $db.Name -T $token -i $setupFile
        if ($LASTEXITCODE -ne 0) {
            Write-Host "  FAILED to create table on $($db.Label)." -ForegroundColor Red
            exit 1
        }
    }
    Write-Host "  Tables created." -ForegroundColor Green
}
else {
    Write-Host "[1/2] Skipping table setup (-SkipSetup). Existing data preserved." -ForegroundColor DarkYellow
}

# ── Step 2: Populate (PARALLEL — both servers at once) ──
Write-Host ""
Write-Host "[2/2] Populating $($RowCount.ToString('N0')) vectors (parallel)..." -ForegroundColor White
Write-Host "  Output from both processes appears directly below (labeled)." -ForegroundColor Yellow
Write-Host "  Processes reconnect every 200K rows to prevent token expiry." -ForegroundColor Yellow

$populateScript = Join-Path $scriptDir "populate-vectors.py"
$popStart = Get-Date
$processes = @()

foreach ($db in $databases) {
    $shortLabel = if ($db.Label -match 'OLD') { "OLD" } else { "NEW" }
    Write-Host "  Starting: $($db.Label) → $($db.Server) / $($db.Name)" -ForegroundColor Gray

    $argList = "`"$populateScript`" --server $($db.Server) --database $($db.Name) --rows $RowCount --batch-size $BatchSize --label $shortLabel"
    $proc = Start-Process -FilePath $PythonPath -ArgumentList $argList -NoNewWindow -PassThru

    $processes += @{ Process = $proc; Label = $db.Label; DB = $db }
}

Write-Host ""
Write-Host "  PIDs: $($processes | ForEach-Object { $_.Process.Id } | Join-String -Separator ', ')" -ForegroundColor DarkGray
Write-Host ""

# Wait for all processes to complete
foreach ($p in $processes) {
    $p.Process.WaitForExit()
}

$popEnd = Get-Date
$popDuration = $popEnd - $popStart

# Check for failures
$popFailed = $false
foreach ($p in $processes) {
    if ($p.Process.ExitCode -ne 0) {
        Write-Host "  FAILED: $($p.Label) populate failed (exit code $($p.Process.ExitCode))." -ForegroundColor Red
        $popFailed = $true
    }
}

if ($popFailed) {
    Write-Host "  One or more populate processes failed." -ForegroundColor Red
    Write-Host "  Re-run with -SkipSetup to resume without losing existing data." -ForegroundColor Yellow
    exit 1
}

Write-Host "  Populates complete ($([math]::Round($popDuration.TotalMinutes, 1)) min total)." -ForegroundColor Green
Write-Host ""
Write-Host "  Next: Run .\run-index-bench.ps1 to create indexes and measure performance." -ForegroundColor Cyan
Write-Host ""
