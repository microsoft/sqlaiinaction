<#
.SYNOPSIS
    Runs the full FP32 vector index benchmark using real OpenAI embeddings.

.DESCRIPTION
    FP32 variant — uses VECTOR(1536) (float32) with real OpenAI text-embedding-3-large
    embeddings from VDBBench (1536 dims, C4 corpus).

    Orchestrates the full benchmark:
      1. Creates the VectorBench table (setup-table.sql)
      2. Imports 1M real OpenAI vectors from parquet files (import-openai-vectors.py)
      3. Creates the DiskANN vector index and times it (create-vector-index.sql)

    Compares index build speed between localhost and Azure SQL DB.

    The parquet files must be downloaded first:
      python download-openai-vectors.py --download-only --rows 1000000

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

.PARAMETER MaxDop
    MAXDOP setting for the index build (0 = use all cores).
    If specified, adds MAXDOP to CREATE VECTOR INDEX WITH clause.

.PARAMETER SqlSimPath
    Path to sqlsim.exe.

.PARAMETER PythonPath
    Path to python.exe.

.PARAMETER SkipImport
    Skip the import step (if data is already loaded).

.PARAMETER SkipSetup
    Skip the table creation step (use when resuming an import that was interrupted).

.PARAMETER DatabaseOnly
    Run against only one database (specify 'Local' or 'Azure').

.EXAMPLE
    # Run full benchmark on both servers
    .\run-openai-bench.ps1 -LocalServer localhost -LocalDatabase vectorbench -AzureServer myserver.database.windows.net -AzureDatabase vectorbench

    # Skip import, rebuild indexes only (with MAXDOP 16)
    .\run-openai-bench.ps1 -LocalServer localhost -LocalDatabase vectorbench -AzureServer myserver.database.windows.net -AzureDatabase vectorbench -SkipImport -MaxDop 16

    # Run only one side
    .\run-openai-bench.ps1 -AzureServer myserver.database.windows.net -AzureDatabase vectorbench -DatabaseOnly Azure
#>

param(
    [string]$LocalServer,

    [string]$LocalDatabase,

    [string]$AzureServer,

    [string]$AzureDatabase,

    [int]$RowCount = 1000000,

    [int]$BatchSize = 10,

    [int]$MaxDop = -1,

    [string]$SqlSimPath = $(if ($env:SQLSIM_PATH) { $env:SQLSIM_PATH } else { 'sqlsim.exe' }),

    [string]$PythonPath = "$env:LOCALAPPDATA\Programs\Python\Python312\python.exe",

    [switch]$SkipImport,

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
if (-not $SkipImport -and -not (Test-Path $PythonPath)) {
    Write-Host "ERROR: python.exe not found at $PythonPath" -ForegroundColor Red
    exit 1
}

# Validate parquet files exist
if (-not $SkipImport) {
    $dataDir = Join-Path $scriptDir "data"
    $parquetFiles = Get-ChildItem -Path $dataDir -Filter "*.parquet" -ErrorAction SilentlyContinue
    if (-not $parquetFiles -or $parquetFiles.Count -eq 0) {
        Write-Host "ERROR: No parquet files in $dataDir" -ForegroundColor Red
        Write-Host "  Download first: python download-openai-vectors.py --download-only --rows $RowCount" -ForegroundColor Yellow
        exit 1
    }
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

# Acquire Azure access token if needed
$token = $null
$needsToken = $databases | Where-Object { $_.Auth -eq "token" }

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Vector Index Benchmark (FP32 — OpenAI)"      -ForegroundColor Cyan
Write-Host " VECTOR(1536) — real OpenAI embeddings"        -ForegroundColor Cyan
foreach ($db in $databases) {
    Write-Host " $($db.Label): $($db.Server) / $($db.Name)" -ForegroundColor Cyan
}
Write-Host " Rows: $($RowCount.ToString('N0'))"          -ForegroundColor Cyan
if ($MaxDop -ge 0) {
    Write-Host " MAXDOP: $MaxDop"                          -ForegroundColor Cyan
}
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""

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

$results = @()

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
if (-not $SkipSetup -and -not $SkipImport) {
    Write-Host ""
    Write-Host "[1/3] Creating VectorBench tables..." -ForegroundColor White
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
elseif ($SkipSetup -and -not $SkipImport) {
    Write-Host "[1/3] Skipping table setup (-SkipSetup). Existing data preserved." -ForegroundColor DarkYellow
}
else {
    Write-Host "[1/3] Skipping table setup (-SkipImport implies data exists)." -ForegroundColor DarkYellow
}

# ── Step 2: Import OpenAI vectors (PARALLEL — both servers at once) ──
if (-not $SkipImport) {
    Write-Host ""
    Write-Host "[2/3] Importing $($RowCount.ToString('N0')) OpenAI vectors (parallel)..." -ForegroundColor White
    Write-Host "  Source: Real OpenAI text-embedding-3-large embeddings (1536 dims)" -ForegroundColor Yellow
    Write-Host "  Processes reconnect every 200K rows to prevent token expiry." -ForegroundColor Yellow

    $importScript = Join-Path $scriptDir "import-openai-vectors.py"
    $popStart = Get-Date
    $processes = @()

    foreach ($db in $databases) {
        $shortLabel = if ($db.Auth -eq 'trusted') { "LOCAL" } else { "AZURE" }
        Write-Host "  Starting: $($db.Label) → $($db.Server) / $($db.Name)" -ForegroundColor Gray

        $argList = "`"$importScript`" --server $($db.Server) --database $($db.Name) --rows $RowCount --batch-size $BatchSize --label $shortLabel"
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
            Write-Host "  FAILED: $($p.Label) import failed (exit code $($p.Process.ExitCode))." -ForegroundColor Red
            $popFailed = $true
        }
    }

    if ($popFailed) {
        Write-Host "  One or more import processes failed." -ForegroundColor Red
        Write-Host "  Re-run with -SkipSetup to resume without losing existing data." -ForegroundColor Yellow
        exit 1
    }

    Write-Host "  Imports complete ($([math]::Round($popDuration.TotalMinutes, 1)) min total)." -ForegroundColor Green
}
else {
    Write-Host ""
    Write-Host "[2/3] Skipping import (-SkipImport)." -ForegroundColor DarkYellow
}

# ── Step 3: Create vector indexes (sequential — so each gets full resources) ──
Write-Host ""
Write-Host "[3/3] Creating DiskANN vector indexes (BENCHMARK)..." -ForegroundColor White
Write-Host "  This is the timed step — comparing localhost vs Azure SQL DB." -ForegroundColor Yellow

# Refresh token before the potentially long index build
if ($needsToken) {
    try {
        $tokenObj = Get-AzAccessToken -ResourceUrl https://database.windows.net
        $token = $tokenObj.Token | ConvertFrom-SecureString -AsPlainText
        Write-Host "  Token refreshed." -ForegroundColor Green
    } catch {
        Write-Host "  WARNING: Token refresh failed, using existing token." -ForegroundColor Yellow
    }
}

# Prepare index SQL with MAXDOP
$indexFileTemplate = Join-Path $scriptDir "create-vector-index.sql"
$indexFileContent = Get-Content -Path $indexFileTemplate -Raw

if ($MaxDop -ge 0) {
    $indexFileContent = $indexFileContent -replace '__MAXDOP__', ", MAXDOP = $MaxDop"
} else {
    $indexFileContent = $indexFileContent -replace '__MAXDOP__', ''
}
$indexFile = Join-Path $scriptDir "create-vector-index-run.sql"
$indexFileContent | Out-File -FilePath $indexFile -Encoding UTF8

# Query actual row count from the first database
$actualRowCount = $RowCount
$firstDb = $databases[0]
if ($firstDb.Auth -eq "trusted") {
    $countOutput = & $SqlSimPath -S $firstDb.Server -d $firstDb.Name -E -Q "DECLARE @c INT; SELECT @c = COUNT(*) FROM dbo.VectorBench; PRINT 'BENCH_ROWCOUNT:' + CAST(@c AS VARCHAR(20))" 2>&1 | Out-String
} else {
    $countOutput = & $SqlSimPath -S $firstDb.Server -d $firstDb.Name -T $token -Q "DECLARE @c INT; SELECT @c = COUNT(*) FROM dbo.VectorBench; PRINT 'BENCH_ROWCOUNT:' + CAST(@c AS VARCHAR(20))" 2>&1 | Out-String
}
if ($countOutput -match 'BENCH_ROWCOUNT:(\d+)') {
    $actualRowCount = [int]$Matches[1]
    Write-Host "  Actual row count: $($actualRowCount.ToString('N0'))" -ForegroundColor Gray
}

$dbIndex = 0
foreach ($db in $databases) {
    $dbIndex++
    Write-Host ""
    Write-Host "  [$dbIndex/$($databases.Count)] Creating DiskANN vector index: $($db.Label)" -ForegroundColor White
    Write-Host "    Server: $($db.Server) / $($db.Name)" -ForegroundColor Gray
    if ($MaxDop -ge 0) {
        Write-Host "    MAXDOP: $MaxDop" -ForegroundColor DarkYellow
    }
    Write-Host "    This may take several minutes..." -ForegroundColor Yellow

    # Refresh token before each index build (for Azure)
    if ($db.Auth -eq "token" -and $dbIndex -gt 1) {
        try {
            $tokenObj = Get-AzAccessToken -ResourceUrl https://database.windows.net
            $token = $tokenObj.Token | ConvertFrom-SecureString -AsPlainText
            Write-Host "    Token refreshed." -ForegroundColor Green
        } catch {
            Write-Host "    WARNING: Token refresh failed, using existing token." -ForegroundColor Yellow
        }
    }

    $logFile = Join-Path $scriptDir "index-openai-$($db.Label -replace '[^a-zA-Z0-9]','_').log"
    $start = Get-Date

    if ($db.Auth -eq "trusted") {
        $output = & $SqlSimPath -S $db.Server -d $db.Name -E -i $indexFile -v 2>&1
    } else {
        $output = & $SqlSimPath -S $db.Server -d $db.Name -T $token -i $indexFile -v 2>&1
    }
    $exitCode = $LASTEXITCODE

    $end = Get-Date
    $dur = $end - $start

    # Save output to log
    $output | Out-File -FilePath $logFile -Encoding UTF8

    # Parse machine-readable markers from SQL output
    $outputStr = ($output | Out-String)
    $sqlBuildSec = $null
    $indexSizeMB = $null

    if ($outputStr -match 'BENCH_BUILD_SECONDS:([\d.]+)') {
        $sqlBuildSec = [decimal]$Matches[1]
    }
    if ($outputStr -match 'BENCH_INDEX_SIZE_MB:([\d.]+)') {
        $indexSizeMB = [decimal]$Matches[1]
    }

    if ($exitCode -eq 0) {
        $buildSec = if ($sqlBuildSec) { $sqlBuildSec } else { [math]::Round($dur.TotalSeconds, 2) }
        $sizeMB = if ($indexSizeMB) { $indexSizeMB } else { 0 }

        Write-Host ""
        Write-Host "    $($db.Label): INDEX CREATED" -ForegroundColor Green
        Write-Host "      Build time: $($buildSec)s ($([math]::Round($buildSec / 60.0, 1)) min)" -ForegroundColor Green
        Write-Host "      Index size: $($sizeMB) MB ($([math]::Round($sizeMB / 1024.0, 2)) GB)" -ForegroundColor Green

        $results += @{
            Label        = $db.Label
            Server       = $db.Server
            Database     = $db.Name
            Duration     = $dur
            BuildTimeSec = $buildSec
            IndexSizeMB  = $sizeMB
            Status       = "PASSED"
        }
    }
    else {
        Write-Host ""
        Write-Host "    $($db.Label): FAILED (exit code $exitCode)" -ForegroundColor Red
        $output | Select-Object -Last 10 | ForEach-Object { Write-Host "      $_" -ForegroundColor DarkGray }

        $results += @{
            Label        = $db.Label
            Server       = $db.Server
            Database     = $db.Name
            Duration     = $dur
            BuildTimeSec = 0
            IndexSizeMB  = 0
            Status       = "FAILED"
        }
    }

    Write-Host "      Log: $logFile" -ForegroundColor DarkGray
}

# ── Summary ──
Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Benchmark Results (FP32 — OpenAI)"           -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host (" {0,-25} {1,-50} {2,-15} {3,-12} {4}" -f "Environment", "Server / Database", "Build Time", "Index Size", "Status")
Write-Host (" {0,-25} {1,-50} {2,-15} {3,-12} {4}" -f "-----------", "------------------", "----------", "----------", "------")

foreach ($r in $results) {
    $timeStr = if ($r.Status -eq "PASSED") {
        "$($r.BuildTimeSec)s"
    } else { "N/A" }
    $sizeStr = if ($r.Status -eq "PASSED" -and $r.IndexSizeMB -gt 0) {
        "$($r.IndexSizeMB) MB"
    } else { "N/A" }

    $serverDb = "$($r.Server) / $($r.Database)"
    $color = if ($r.Status -eq "PASSED") { "Green" } else { "Red" }
    Write-Host (" {0,-25} {1,-50} {2,-15} {3,-12} {4}" -f $r.Label, $serverDb, $timeStr, $sizeStr, $r.Status) -ForegroundColor $color
}

$speedup = $null
if ($results.Count -eq 2 -and $results[0].Status -eq "PASSED" -and $results[1].Status -eq "PASSED") {
    $localTime = $results[0].BuildTimeSec
    $azureTime = $results[1].BuildTimeSec
    if ($azureTime -gt 0 -and $localTime -gt 0) {
        if ($localTime -gt $azureTime) {
            $speedup = [math]::Round($localTime / $azureTime, 1)
            Write-Host ""
            Write-Host " Azure SQL DB: ${speedup}x faster than localhost" -ForegroundColor Cyan
        } else {
            $speedup = [math]::Round($azureTime / $localTime, 1)
            Write-Host ""
            Write-Host " localhost: ${speedup}x faster than Azure SQL DB" -ForegroundColor Cyan
        }
    }
}

# ── Save results to JSON ──
$benchJson = @{
    benchmark  = "Vector Index Build (DiskANN) — FP32 — OpenAI Embeddings"
    timestamp  = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
    rowCount   = $actualRowCount
    maxDop     = if ($MaxDop -ge 0) { $MaxDop } else { "default" }
    vectorDim  = 1536
    vectorType = "float32"
    dataSource = "OpenAI text-embedding-3-large (VDBBench, C4 corpus)"
    results    = @()
}

foreach ($r in $results) {
    $benchJson.results += @{
        label       = $r.Label
        server      = $r.Server
        database    = $r.Database
        buildTimeSec = $r.BuildTimeSec
        buildTimeMin = [math]::Round($r.BuildTimeSec / 60.0, 1)
        indexSizeMB  = $r.IndexSizeMB
        indexSizeGB  = [math]::Round($r.IndexSizeMB / 1024.0, 2)
        status       = $r.Status
    }
}

if ($speedup) {
    $benchJson.speedup = $speedup
}

$jsonPath = Join-Path $scriptDir "bench-results-openai-$actualRowCount.json"
$benchJson | ConvertTo-Json -Depth 5 | Out-File -FilePath $jsonPath -Encoding UTF8
Write-Host ""
Write-Host "  Results saved: $jsonPath" -ForegroundColor Green

# ── Generate HTML chart ──
$jsonDataInline = $benchJson | ConvertTo-Json -Depth 5
$htmlPath = Join-Path $scriptDir "bench-results-openai-$actualRowCount.html"

$maxDopLabel = if ($MaxDop -ge 0) { " (MAXDOP $MaxDop)" } else { "" }

$htmlContent = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Vector Index Benchmark (FP32 — OpenAI) — localhost vs Azure SQL DB</title>
<script src="https://cdn.jsdelivr.net/npm/chart.js@4"></script>
<style>
  * { margin: 0; padding: 0; box-sizing: border-box; }
  body { font-family: 'Segoe UI', system-ui, -apple-system, sans-serif; background: #0d1117; color: #e6edf3; padding: 40px; }
  h1 { font-size: 28px; font-weight: 600; margin-bottom: 8px; color: #58a6ff; }
  .subtitle { color: #8b949e; font-size: 14px; margin-bottom: 32px; }
  .cards { display: flex; gap: 24px; margin-bottom: 32px; flex-wrap: wrap; }
  .card { background: #161b22; border: 1px solid #30363d; border-radius: 12px; padding: 24px; flex: 1; min-width: 200px; }
  .card-label { font-size: 12px; color: #8b949e; text-transform: uppercase; letter-spacing: 1px; margin-bottom: 8px; }
  .card-value { font-size: 36px; font-weight: 700; color: #58a6ff; }
  .card-value.speedup { color: #3fb950; }
  .card-unit { font-size: 14px; color: #8b949e; margin-left: 4px; }
  .charts { display: flex; gap: 24px; flex-wrap: wrap; }
  .chart-box { background: #161b22; border: 1px solid #30363d; border-radius: 12px; padding: 24px; flex: 1; min-width: 400px; }
  .chart-box h2 { font-size: 16px; font-weight: 600; margin-bottom: 16px; color: #e6edf3; }
  canvas { max-height: 400px; }
  .meta { margin-top: 32px; color: #484f58; font-size: 12px; }
  .meta span { margin-right: 24px; }
  .table-wrap { margin-top: 32px; }
  table { width: 100%; border-collapse: collapse; }
  th { text-align: left; padding: 12px 16px; border-bottom: 2px solid #30363d; color: #8b949e; font-size: 12px; text-transform: uppercase; letter-spacing: 1px; }
  td { padding: 12px 16px; border-bottom: 1px solid #21262d; font-size: 14px; }
  tr:hover td { background: #161b22; }
  .status-passed { color: #3fb950; font-weight: 600; }
  .status-failed { color: #f85149; font-weight: 600; }
</style>
</head>
<body>

<h1>Vector Index Benchmark (FP32 — OpenAI Embeddings)</h1>
<p class="subtitle">DiskANN index build on $($actualRowCount.ToString('N0')) vectors (1536-dim, float32)$maxDopLabel — localhost vs Azure SQL DB<br>Data: OpenAI text-embedding-3-large (VDBBench, C4 corpus)</p>

<div class="cards" id="cards"></div>
<div class="charts">
  <div class="chart-box">
    <h2>Index Build Time</h2>
    <canvas id="timeChart"></canvas>
  </div>
  <div class="chart-box">
    <h2>Index Size on Disk</h2>
    <canvas id="sizeChart"></canvas>
  </div>
</div>

<div class="table-wrap">
  <table id="resultsTable">
    <thead>
      <tr><th>Environment</th><th>Server</th><th>Database</th><th>Build Time</th><th>Index Size</th><th>Status</th></tr>
    </thead>
    <tbody></tbody>
  </table>
</div>

<div class="meta" id="meta"></div>

<script>
const data = $jsonDataInline;

// Cards
const cardsEl = document.getElementById('cards');
data.results.forEach(r => {
  const card = document.createElement('div');
  card.className = 'card';
  card.innerHTML = '<div class="card-label">' + r.label + '</div>' +
    '<div class="card-value">' + r.buildTimeSec + '<span class="card-unit">sec</span></div>' +
    '<div style="margin-top:8px; color:#8b949e; font-size:13px">' +
    (r.indexSizeMB > 0 ? r.indexSizeMB + ' MB (' + r.indexSizeGB + ' GB)' : 'N/A') + '</div>';
  cardsEl.appendChild(card);
});
if (data.speedup) {
  const card = document.createElement('div');
  card.className = 'card';
  card.innerHTML = '<div class="card-label">Comparison</div>' +
    '<div class="card-value speedup">' + data.speedup + '<span class="card-unit">x</span></div>' +
    '<div style="margin-top:8px; color:#8b949e; font-size:13px">Relative performance</div>';
  cardsEl.appendChild(card);
}

// Chart colors
const colors = ['#f78166', '#58a6ff'];
const labels = data.results.map(r => r.label);

// Build Time chart
new Chart(document.getElementById('timeChart'), {
  type: 'bar',
  data: {
    labels: labels,
    datasets: [{
      label: 'Build Time (seconds)',
      data: data.results.map(r => r.buildTimeSec),
      backgroundColor: colors.slice(0, data.results.length),
      borderColor: colors.slice(0, data.results.length),
      borderWidth: 1,
      borderRadius: 6
    }]
  },
  options: {
    responsive: true,
    plugins: { legend: { display: false } },
    scales: {
      y: { beginAtZero: true, title: { display: true, text: 'Seconds', color: '#8b949e' },
           ticks: { color: '#8b949e' }, grid: { color: '#21262d' } },
      x: { ticks: { color: '#8b949e' }, grid: { display: false } }
    }
  }
});

// Index Size chart
new Chart(document.getElementById('sizeChart'), {
  type: 'bar',
  data: {
    labels: labels,
    datasets: [{
      label: 'Index Size (MB)',
      data: data.results.map(r => r.indexSizeMB),
      backgroundColor: colors.slice(0, data.results.length),
      borderColor: colors.slice(0, data.results.length),
      borderWidth: 1,
      borderRadius: 6
    }]
  },
  options: {
    responsive: true,
    plugins: { legend: { display: false } },
    scales: {
      y: { beginAtZero: true, title: { display: true, text: 'MB', color: '#8b949e' },
           ticks: { color: '#8b949e' }, grid: { color: '#21262d' } },
      x: { ticks: { color: '#8b949e' }, grid: { display: false } }
    }
  }
});

// Table
const tbody = document.querySelector('#resultsTable tbody');
data.results.forEach(r => {
  const tr = document.createElement('tr');
  const statusClass = r.status === 'PASSED' ? 'status-passed' : 'status-failed';
  tr.innerHTML = '<td>' + r.label + '</td><td>' + r.server + '</td><td>' + r.database + '</td>' +
    '<td>' + r.buildTimeSec + 's (' + r.buildTimeMin + ' min)</td>' +
    '<td>' + (r.indexSizeMB > 0 ? r.indexSizeMB + ' MB' : 'N/A') + '</td>' +
    '<td class="' + statusClass + '">' + r.status + '</td>';
  tbody.appendChild(tr);
});

// Meta
document.getElementById('meta').innerHTML =
  '<span>Rows: ' + data.rowCount.toLocaleString() + '</span>' +
  '<span>Vector: ' + data.vectorDim + '-dim ' + data.vectorType + '</span>' +
  '<span>Data: ' + (data.dataSource || 'N/A') + '</span>' +
  '<span>Index: DiskANN (cosine)</span>' +
  '<span>MAXDOP: ' + data.maxDop + '</span>' +
  '<span>Generated: ' + data.timestamp + '</span>';
</script>
</body>
</html>
"@

$htmlContent | Out-File -FilePath $htmlPath -Encoding UTF8
Write-Host "  Chart page:  $htmlPath" -ForegroundColor Green
Write-Host ""
Write-Host "  Open in browser: start `"$htmlPath`"" -ForegroundColor DarkGray
Write-Host ""
