<#
.SYNOPSIS
    Full end-to-end FP32 benchmark with real OpenAI embeddings.

.DESCRIPTION
    Runs the complete pipeline:
      1. Downloads OpenAI parquet files from VDBBench S3 (if not already present)
      2. Drops indexes and truncates tables on both targets
      3. Imports 1M real OpenAI embeddings into both databases (parallel)
      4. Builds DiskANN vector indexes on both (sequential)
      5. Outputs JSON + HTML results

.PARAMETER LocalServer
    Localhost SQL Server instance.

.PARAMETER LocalDatabase
    Database on localhost.

.PARAMETER AzureServer
    Azure SQL DB server.

.PARAMETER AzureDatabase
    Database on Azure SQL DB.

.PARAMETER MaxDop
    MAXDOP for index build (default: -1 = server default).

.PARAMETER RowCount
    Rows to import (default: 1000000).

.PARAMETER BatchSize
    Rows per INSERT batch (default: 10).

.PARAMETER SkipDownload
    Skip the parquet download step (files already present).

.PARAMETER SkipImport
    Skip the import step (data already loaded).

.PARAMETER DatabaseOnly
    Run against only one database ('Local' or 'Azure').

.EXAMPLE
    # Full run on both
    .\run-full-bench.ps1 -LocalServer localhost -LocalDatabase vectorbench_fp32 `
        -AzureServer zavafinsql.database.windows.net -AzureDatabase zavafinvector2 -MaxDop 16

    # Skip download (already have parquet files)
    .\run-full-bench.ps1 -LocalServer localhost -LocalDatabase vectorbench_fp32 `
        -AzureServer zavafinsql.database.windows.net -AzureDatabase zavafinvector2 -MaxDop 16 -SkipDownload
#>

param(
    [string]$LocalServer,
    [string]$LocalDatabase,
    [string]$AzureServer,
    [string]$AzureDatabase,
    [int]$MaxDop = -1,
    [int]$RowCount = 1000000,
    [int]$BatchSize = 10,
    [string]$SqlSimPath = $(if ($env:SQLSIM_PATH) { $env:SQLSIM_PATH } else { 'sqlsim.exe' }),
    [string]$PythonPath = "$env:LOCALAPPDATA\Programs\Python\Python312\python.exe",
    [switch]$SkipDownload,
    [switch]$SkipImport,
    [ValidateSet('Local', 'Azure')]
    [string]$DatabaseOnly
)

$ErrorActionPreference = "Stop"
$scriptDir = $PSScriptRoot
$totalStart = Get-Date

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " FP32 Vector Index Bench — Full Pipeline"    -ForegroundColor Cyan
Write-Host " Real OpenAI Embeddings (1536 dims)"         -ForegroundColor Cyan
Write-Host " Source: VDBBench / text-embedding-3-large"   -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""

# ── Step 1: Download parquet files ──
if (-not $SkipDownload) {
    Write-Host "[1/4] Downloading OpenAI embeddings from S3..." -ForegroundColor White
    $downloadScript = Join-Path $scriptDir "download-openai-vectors.py"
    & $PythonPath $downloadScript --download-only --rows $RowCount
    if ($LASTEXITCODE -ne 0) {
        Write-Host "  FAILED: Download failed." -ForegroundColor Red
        exit 1
    }
    Write-Host "  Download complete." -ForegroundColor Green
} else {
    Write-Host "[1/4] Skipping download (-SkipDownload)." -ForegroundColor DarkYellow
}
Write-Host ""

# ── Step 2: Truncate tables ──
if (-not $SkipImport) {
    Write-Host "[2/4] Dropping indexes and truncating tables..." -ForegroundColor White

    # Acquire token for Azure
    $token = $null
    $needsAzure = ($AzureServer -and $AzureDatabase -and ($DatabaseOnly -ne 'Local'))
    if ($needsAzure) {
        Write-Host "  Acquiring Azure access token..." -ForegroundColor Yellow
        $token = az account get-access-token --resource https://database.windows.net --query accessToken -o tsv
        if ($LASTEXITCODE -ne 0) {
            Write-Host "  FAILED: Token acquisition failed. Run 'az login' first." -ForegroundColor Red
            exit 1
        }
        Write-Host "  Token acquired." -ForegroundColor Green
    }

    $truncateSql = @"
IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_VectorBench_Vec' AND object_id = OBJECT_ID('dbo.VectorBench'))
    DROP INDEX IX_VectorBench_Vec ON dbo.VectorBench;
TRUNCATE TABLE dbo.VectorBench;
SELECT 'Truncated. Rows=' + CAST(COUNT(*) AS VARCHAR) FROM dbo.VectorBench;
"@

    if ($LocalServer -and $LocalDatabase -and ($DatabaseOnly -ne 'Azure')) {
        Write-Host "  localhost: $LocalServer / $LocalDatabase" -ForegroundColor Gray
        & $SqlSimPath -S $LocalServer -d $LocalDatabase -E -Q $truncateSql
        if ($LASTEXITCODE -ne 0) {
            Write-Host "  FAILED: localhost truncate failed." -ForegroundColor Red
            exit 1
        }
    }

    if ($needsAzure) {
        Write-Host "  Azure: $AzureServer / $AzureDatabase" -ForegroundColor Gray
        & $SqlSimPath -S $AzureServer -d $AzureDatabase -T $token -Q $truncateSql
        if ($LASTEXITCODE -ne 0) {
            Write-Host "  FAILED: Azure truncate failed." -ForegroundColor Red
            exit 1
        }
    }
    Write-Host "  Tables truncated." -ForegroundColor Green
} else {
    Write-Host "[2/4] Skipping truncate + import (-SkipImport)." -ForegroundColor DarkYellow
}
Write-Host ""

# ── Step 3: Import OpenAI vectors ──
if (-not $SkipImport) {
    Write-Host "[3/4] Importing $($RowCount.ToString('N0')) OpenAI vectors..." -ForegroundColor White

    $dbOnlyArg = if ($DatabaseOnly) { "-DatabaseOnly $DatabaseOnly" } else { "" }
    $loadArgs = @()
    if ($LocalServer)   { $loadArgs += "-LocalServer", $LocalServer }
    if ($LocalDatabase) { $loadArgs += "-LocalDatabase", $LocalDatabase }
    if ($AzureServer)   { $loadArgs += "-AzureServer", $AzureServer }
    if ($AzureDatabase) { $loadArgs += "-AzureDatabase", $AzureDatabase }
    $loadArgs += "-RowCount", $RowCount, "-BatchSize", $BatchSize, "-SkipSetup"
    if ($DatabaseOnly) { $loadArgs += "-DatabaseOnly", $DatabaseOnly }

    $loadScript = Join-Path $scriptDir "load-data-index-bench.ps1"
    & $loadScript @loadArgs
    if ($LASTEXITCODE -ne 0) {
        Write-Host "  FAILED: Import failed." -ForegroundColor Red
        exit 1
    }
    Write-Host "  Import complete." -ForegroundColor Green
} else {
    Write-Host "[3/4] Skipping import (-SkipImport)." -ForegroundColor DarkYellow
}
Write-Host ""

# ── Step 4: Build indexes ──
Write-Host "[4/4] Building DiskANN vector indexes..." -ForegroundColor White

$benchArgs = @()
if ($LocalServer)   { $benchArgs += "-LocalServer", $LocalServer }
if ($LocalDatabase) { $benchArgs += "-LocalDatabase", $LocalDatabase }
if ($AzureServer)   { $benchArgs += "-AzureServer", $AzureServer }
if ($AzureDatabase) { $benchArgs += "-AzureDatabase", $AzureDatabase }
if ($MaxDop -ge 0)  { $benchArgs += "-MaxDop", $MaxDop }
if ($DatabaseOnly)  { $benchArgs += "-DatabaseOnly", $DatabaseOnly }

$benchScript = Join-Path $scriptDir "run-index-bench.ps1"
& $benchScript @benchArgs
if ($LASTEXITCODE -ne 0) {
    Write-Host "  FAILED: Index build failed." -ForegroundColor Red
    exit 1
}

$totalEnd = Get-Date
$totalDuration = $totalEnd - $totalStart
Write-Host ""
Write-Host "============================================" -ForegroundColor Green
Write-Host " Full pipeline complete"                      -ForegroundColor Green
Write-Host " Total time: $([math]::Round($totalDuration.TotalMinutes, 1)) minutes" -ForegroundColor Green
Write-Host "============================================" -ForegroundColor Green
Write-Host ""
