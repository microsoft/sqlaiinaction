<#
.SYNOPSIS
    Loads random vectors into VectorBench tables on localhost and/or Azure SQL DB.

.DESCRIPTION
    Prepares data for the FP32 vector index benchmark (VECTOR(1536)):
      1. Creates the VectorBench table (setup-table.sql) — WARNING: drops existing table!
      2. Populates random vectors via populate-vectors.py in parallel

    Run this BEFORE run-index-bench.ps1.
    The populate step is resumable — if interrupted, re-run with -SkipSetup to avoid
    dropping the table and losing existing rows.

.PARAMETER LocalServer
    The localhost SQL Server instance.

.PARAMETER LocalDatabase
    The database on the local server.

.PARAMETER AzureServer
    The Azure SQL DB server (e.g., myserver.database.windows.net).

.PARAMETER AzureDatabase
    The database on Azure SQL DB.

.PARAMETER RowCount
    Number of vectors to insert (default: 1000000).

.PARAMETER BatchSize
    Rows per INSERT batch in import-openai-vectors.py (default: 10).

.PARAMETER SqlSimPath
    Path to sqlsim.exe.

.PARAMETER PythonPath
    Path to python.exe.

.PARAMETER SkipSetup
    Skip the table creation step (use when resuming a populate that was interrupted).

.PARAMETER DatabaseOnly
    Run against only one database (specify 'Local' or 'Azure').

.EXAMPLE
    # Full setup + populate on both servers
    .\load-data-index-bench.ps1 -LocalServer localhost -LocalDatabase vectorbench -AzureServer myserver.database.windows.net -AzureDatabase vectorbench

    # Resume populate (skip table creation to preserve existing rows)
    .\load-data-index-bench.ps1 -LocalServer localhost -LocalDatabase vectorbench -AzureServer myserver.database.windows.net -AzureDatabase vectorbench -SkipSetup

    # Load only one side
    .\load-data-index-bench.ps1 -AzureServer myserver.database.windows.net -AzureDatabase vectorbench -DatabaseOnly Azure
#>

param(
    [string]$LocalServer,

    [string]$LocalDatabase,

    [string]$AzureServer,

    [string]$AzureDatabase,

    [int]$RowCount = 1000000,

    [int]$BatchSize = 10,

    [string]$SqlSimPath = $(if ($env:SQLSIM_PATH) { $env:SQLSIM_PATH } else { 'sqlsim.exe' }),

    [string]$PythonPath = "$env:LOCALAPPDATA\Programs\Python\Python312\python.exe",

    [switch]$SkipSetup,

    [ValidateSet('Local', 'Azure')]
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
if ($LocalServer -and $LocalDatabase -and ($DatabaseOnly -ne 'Azure')) {
    $databases += @{ Server = $LocalServer; Name = $LocalDatabase; Label = "localhost"; Auth = "trusted" }
}
if ($AzureServer -and $AzureDatabase -and ($DatabaseOnly -ne 'Local')) {
    $databases += @{ Server = $AzureServer; Name = $AzureDatabase; Label = "Azure SQL DB"; Auth = "token" }
}

if ($databases.Count -eq 0) {
    Write-Host "ERROR: Specify at least -LocalServer/-LocalDatabase or -AzureServer/-AzureDatabase" -ForegroundColor Red
    exit 1
}

# Header
Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Vector Index Benchmark (FP32) — Data Load"  -ForegroundColor Cyan
Write-Host " VECTOR(1536) — float32"                      -ForegroundColor Cyan
foreach ($db in $databases) {
    Write-Host " $($db.Label): $($db.Server) / $($db.Name)" -ForegroundColor Cyan
}
Write-Host " Rows: $($RowCount.ToString('N0'))"          -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""

# Acquire Azure access token if needed
$token = $null
$needsToken = $databases | Where-Object { $_.Auth -eq "token" }
if ($needsToken) {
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
}

# ── Step 0: Create database on localhost if needed ──
foreach ($db in $databases) {
    if ($db.Auth -eq "trusted") {
        Write-Host "  Checking if database '$($db.Name)' exists on $($db.Server)..." -ForegroundColor Gray
        & $SqlSimPath -S $db.Server -E -Q "IF DB_ID('$($db.Name)') IS NULL BEGIN PRINT 'Creating database $($db.Name)...'; CREATE DATABASE [$($db.Name)]; PRINT 'Database created.'; END ELSE PRINT 'Database $($db.Name) already exists.';"
        if ($LASTEXITCODE -ne 0) {
            Write-Host "  FAILED to check/create database on $($db.Label)." -ForegroundColor Red
            exit 1
        }
    }
}

# ── Step 1: Create tables (sequential, fast) ──
if (-not $SkipSetup) {
    Write-Host ""
    Write-Host "[1/2] Creating VectorBench tables..." -ForegroundColor White
    Write-Host "  WARNING: This drops and recreates the table (existing data will be lost)." -ForegroundColor Yellow
    $setupFile = Join-Path $scriptDir "setup-table.sql"

    foreach ($db in $databases) {
        Write-Host "  $($db.Label): $($db.Server) / $($db.Name)" -ForegroundColor Gray
        if ($db.Auth -eq "trusted") {
            & $SqlSimPath -S $db.Server -d $db.Name -E -i $setupFile
        } else {
            & $SqlSimPath -S $db.Server -d $db.Name -T $token -i $setupFile
        }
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
Write-Host "[2/2] Populating $($RowCount.ToString('N0')) random vectors (parallel)..." -ForegroundColor White
Write-Host "  Processes reconnect every 200K rows to prevent token expiry." -ForegroundColor Yellow

$populateScript = Join-Path $scriptDir "populate-vectors.py"
$popStart = Get-Date
$processes = @()

foreach ($db in $databases) {
    $shortLabel = if ($db.Auth -eq 'trusted') { "LOCAL" } else { "AZURE" }
    Write-Host "  Starting: $($db.Label) → $($db.Server) / $($db.Name)" -ForegroundColor Gray

    $argList = "`"$populateScript`" --server $($db.Server) --database $($db.Name) --rows $RowCount --batch-size $BatchSize --label $shortLabel --seed 42"
    if ($db.Auth -eq "trusted") {
        $argList += " --trusted"
    }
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
