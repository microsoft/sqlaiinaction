<#
.SYNOPSIS
    Runs the full FP32 vector index benchmark comparing localhost to Azure SQL DB.

.DESCRIPTION
    FP32 variant — uses VECTOR(1536) (float32) instead of VECTOR(3072, float16).

    Orchestrates the full benchmark:
      1. Creates the VectorBench table (setup-table.sql)
      2. Populates 1M random vectors (populate-vectors.py)
      3. Creates the DiskANN vector index and times it (create-vector-index.sql)

    Compares index build speed between localhost and Azure SQL DB.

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
    Rows per INSERT batch in populate-vectors.py (default: 10).

.PARAMETER SqlSimPath
    Path to sqlsim.exe.

.PARAMETER PythonPath
    Path to python.exe.

.PARAMETER SkipPopulate
    Skip the populate step (if data is already loaded).

.PARAMETER DatabaseOnly
    Run against only one database (specify 'Local' or 'Azure').

.EXAMPLE
    # Run full benchmark on both servers
    .\run-bench.ps1 -LocalServer localhost -LocalDatabase vectorbench -AzureServer myserver.database.windows.net -AzureDatabase vectorbench

    # Run only the index creation (skip populate)
    .\run-bench.ps1 -LocalServer localhost -LocalDatabase vectorbench -AzureServer myserver.database.windows.net -AzureDatabase vectorbench -SkipPopulate

    # Run only one side
    .\run-bench.ps1 -AzureServer myserver.database.windows.net -AzureDatabase vectorbench -DatabaseOnly Azure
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

    [switch]$SkipPopulate,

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

# Acquire Azure access token if needed
$token = $null
$needsToken = $databases | Where-Object { $_.Auth -eq "token" }

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Vector Index Benchmark (FP32)"               -ForegroundColor Cyan
Write-Host " VECTOR(1536) — float32"                       -ForegroundColor Cyan
foreach ($db in $databases) {
    Write-Host " $($db.Label): $($db.Server) / $($db.Name)" -ForegroundColor Cyan
}
Write-Host " Rows: $($RowCount.ToString('N0'))"          -ForegroundColor Cyan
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
Write-Host ""
Write-Host "[1/3] Creating VectorBench tables..." -ForegroundColor White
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

# ── Step 2: Populate (PARALLEL — both servers at once) ──
if (-not $SkipPopulate) {
    Write-Host ""
    Write-Host "[2/3] Populating $($RowCount.ToString('N0')) vectors (parallel)..." -ForegroundColor White
    Write-Host "  Output from both processes appears directly below (labeled)." -ForegroundColor Yellow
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
        Write-Host "  One or more populate processes failed. Aborting." -ForegroundColor Red
        exit 1
    }

    Write-Host "  Both populates complete ($([math]::Round($popDuration.TotalMinutes, 1)) min total)." -ForegroundColor Green
}
else {
    Write-Host ""
    Write-Host "[2/3] Skipping populate (-SkipPopulate)." -ForegroundColor DarkYellow
}

# ── Step 3: Create vector indexes (PARALLEL — the benchmark) ──
Write-Host ""
Write-Host "[3/3] Creating DiskANN vector indexes (BENCHMARK — parallel)..." -ForegroundColor White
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

$indexFile = Join-Path $scriptDir "create-vector-index.sql"
$idxJobs = @()

foreach ($db in $databases) {
    $logFile = Join-Path $scriptDir "index-$($db.Label -replace '[^a-zA-Z0-9]','_').log"
    Write-Host "  Starting index build: $($db.Label) → $($db.Server) / $($db.Name)" -ForegroundColor Gray

    if ($db.Auth -eq "trusted") {
        $job = Start-Job -ScriptBlock {
            param($sqlsim, $server, $database, $indexSql)
            $start = Get-Date
            $output = & $sqlsim -S $server -d $database -E -i $indexSql -v 2>&1
            $end = Get-Date
            @{
                Output   = $output
                Start    = $start
                End      = $end
                Duration = ($end - $start)
                ExitCode = $LASTEXITCODE
            }
        } -ArgumentList $SqlSimPath, $db.Server, $db.Name, $indexFile
    } else {
        $job = Start-Job -ScriptBlock {
            param($sqlsim, $server, $database, $tok, $indexSql)
            $start = Get-Date
            $output = & $sqlsim -S $server -d $database -T $tok -i $indexSql -v 2>&1
            $end = Get-Date
            @{
                Output   = $output
                Start    = $start
                End      = $end
                Duration = ($end - $start)
                ExitCode = $LASTEXITCODE
            }
        } -ArgumentList $SqlSimPath, $db.Server, $db.Name, $token, $indexFile
    }

    $idxJobs += @{ Job = $job; Label = $db.Label; LogFile = $logFile; DB = $db }
}

# Wait for index jobs to complete
Write-Host ""
$idxStart = Get-Date
$lastUpdate = Get-Date

while ($idxJobs | Where-Object { $_.Job.State -eq 'Running' }) {
    $now = Get-Date
    if (($now - $lastUpdate).TotalSeconds -ge 30) {
        $elapsed = [math]::Round(($now - $idxStart).TotalMinutes, 1)
        $running = ($idxJobs | Where-Object { $_.Job.State -eq 'Running' }).Count
        Write-Host "  Waiting... ($elapsed min elapsed, $running job(s) still running)" -ForegroundColor DarkGray
        $lastUpdate = $now
    }
    Start-Sleep -Seconds 5
}

# Collect index results and parse benchmark data
foreach ($j in $idxJobs) {
    $result = Receive-Job -Job $j.Job
    $db = $j.DB

    # Parse machine-readable markers from SQL output
    $outputStr = ($result.Output | Out-String)
    $sqlBuildSec = $null
    $indexSizeMB = $null

    if ($outputStr -match 'BENCH_BUILD_SECONDS:([\d.]+)') {
        $sqlBuildSec = [decimal]$Matches[1]
    }
    if ($outputStr -match 'BENCH_INDEX_SIZE_MB:([\d.]+)') {
        $indexSizeMB = [decimal]$Matches[1]
    }

    if ($result.ExitCode -eq 0) {
        $dur = $result.Duration
        $buildSec = if ($sqlBuildSec) { $sqlBuildSec } else { [math]::Round($dur.TotalSeconds, 2) }
        $sizeMB = if ($indexSizeMB) { $indexSizeMB } else { 0 }

        Write-Host ""
        Write-Host "  $($j.Label): INDEX CREATED" -ForegroundColor Green
        Write-Host "    Build time: $($buildSec)s ($([math]::Round($buildSec / 60.0, 1)) min)" -ForegroundColor Green
        Write-Host "    Index size: $($sizeMB) MB ($([math]::Round($sizeMB / 1024.0, 2)) GB)" -ForegroundColor Green

        $results += @{
            Label        = $j.Label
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
        Write-Host "  $($j.Label): FAILED (exit code $($result.ExitCode))" -ForegroundColor Red
        $results += @{
            Label        = $j.Label
            Server       = $db.Server
            Database     = $db.Name
            Duration     = $result.Duration
            BuildTimeSec = 0
            IndexSizeMB  = 0
            Status       = "FAILED"
        }
    }

    # Save output to log
    $result.Output | Out-File -FilePath $j.LogFile -Encoding UTF8
    Write-Host "    Log: $($j.LogFile)" -ForegroundColor DarkGray

    Remove-Job -Job $j.Job -Force
}

# Summary
Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Benchmark Results (FP32)"                    -ForegroundColor Cyan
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
    benchmark  = "Vector Index Build (DiskANN) — FP32"
    timestamp  = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
    rowCount   = $RowCount
    vectorDim  = 1536
    vectorType = "float32"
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

$jsonPath = Join-Path $scriptDir "bench-results.json"
$benchJson | ConvertTo-Json -Depth 5 | Out-File -FilePath $jsonPath -Encoding UTF8
Write-Host ""
Write-Host "  Results saved: $jsonPath" -ForegroundColor Green

# ── Generate HTML chart ──
$jsonDataInline = $benchJson | ConvertTo-Json -Depth 5
$htmlPath = Join-Path $scriptDir "bench-results.html"

$htmlContent = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Vector Index Benchmark (FP32) — localhost vs Azure SQL DB</title>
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

<h1>Vector Index Benchmark (FP32)</h1>
<p class="subtitle">DiskANN index build on 1M vectors (1536-dim, float32) — localhost vs Azure SQL DB</p>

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
  '<span>Index: DiskANN (cosine)</span>' +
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
