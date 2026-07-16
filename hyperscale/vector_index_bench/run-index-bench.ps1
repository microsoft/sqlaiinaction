<#
.SYNOPSIS
    Runs the vector index benchmark — creates DiskANN indexes and compares build performance.

.DESCRIPTION
    Creates DiskANN vector indexes on both servers (sequentially) and measures:
      - Index build time (seconds)
      - Index size on disk (MB)

    Generates bench-results.json and bench-results.html (Chart.js dashboard).

    Run this AFTER load-data-index-bench.ps1 has populated 1M rows on both servers.

.PARAMETER OldServer
    The Azure SQL server running the OLD build (before quantization improvement).

.PARAMETER OldDatabase
    The database on the old server.

.PARAMETER NewServer
    The Azure SQL server running the NEW build (with quantization improvement).

.PARAMETER NewDatabase
    The database on the new server.

.PARAMETER MaxDop
    MAXDOP setting for the index build (0 = use all cores). If specified,
    temporarily sets the database MAXDOP before each index build and restores
    the original value afterward.

.PARAMETER SqlSimPath
    Path to sqlsim.exe.

.PARAMETER DatabaseOnly
    Run against only one database (specify 'Old' or 'New').

.EXAMPLE
    # Run benchmark on both servers
    .\run-index-bench.ps1 -OldServer old.database.windows.net -OldDatabase vectorbench -NewServer new.database.windows.net -NewDatabase vectorbench

    # Run only the new server
    .\run-index-bench.ps1 -NewServer new.database.windows.net -NewDatabase vectorbench -DatabaseOnly New
#>

param(
    [string]$OldServer,

    [string]$OldDatabase,

    [string]$NewServer,

    [string]$NewDatabase,

    [int]$MaxDop = -1,

    [string]$SqlSimPath = $(if ($env:SQLSIM_PATH) { $env:SQLSIM_PATH } else { 'sqlsim.exe' }),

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

# Acquire Azure access token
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

# Query actual row count from the first database
$firstDb = $databases[0]
$countOutput = & $SqlSimPath -S $firstDb.Server -d $firstDb.Name -T $token -Q "DECLARE @c INT; SELECT @c = COUNT(*) FROM dbo.VectorBench; PRINT 'BENCH_ROWCOUNT:' + CAST(@c AS VARCHAR(20))" 2>&1 | Out-String
$RowCount = 0
if ($countOutput -match 'BENCH_ROWCOUNT:(\d+)') {
    $RowCount = [int]$Matches[1]
}
if ($RowCount -eq 0) {
    Write-Host "WARNING: Could not determine row count from $($firstDb.Server) / $($firstDb.Name)" -ForegroundColor Yellow
}

# Header
Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Vector Index Benchmark — Index Build"       -ForegroundColor Cyan
foreach ($db in $databases) {
    Write-Host " $($db.Label): $($db.Server) / $($db.Name)" -ForegroundColor Cyan
}
Write-Host " Rows: $($RowCount.ToString('N0'))"          -ForegroundColor Cyan
if ($MaxDop -ge 0) {
    Write-Host " MAXDOP: $MaxDop"                          -ForegroundColor Cyan
}
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""

$results = @()
$indexFileTemplate = Join-Path $scriptDir "create-vector-index.sql"
$indexFileContent = Get-Content -Path $indexFileTemplate -Raw

# Inject MAXDOP into the CREATE VECTOR INDEX WITH clause
if ($MaxDop -ge 0) {
    $indexFileContent = $indexFileContent -replace '__MAXDOP__', ", MAXDOP = $MaxDop"
} else {
    $indexFileContent = $indexFileContent -replace '__MAXDOP__', ''
}
$indexFile = Join-Path $scriptDir "create-vector-index-run.sql"
$indexFileContent | Out-File -FilePath $indexFile -Encoding UTF8

# ── Create vector indexes (sequential — so each gets full resources) ──
$dbIndex = 0
foreach ($db in $databases) {
    $dbIndex++
    Write-Host ""
    Write-Host "[$dbIndex/$($databases.Count)] Creating DiskANN vector index: $($db.Label)" -ForegroundColor White
    Write-Host "  Server: $($db.Server) / $($db.Name)" -ForegroundColor Gray
    Write-Host "  This may take several minutes..." -ForegroundColor Yellow

    # Refresh token before each index build
    if ($dbIndex -gt 1) {
        try {
            $tokenObj = Get-AzAccessToken -ResourceUrl https://database.windows.net
            $token = $tokenObj.Token | ConvertFrom-SecureString -AsPlainText
            Write-Host "  Token refreshed." -ForegroundColor Green
        } catch {
            Write-Host "  WARNING: Token refresh failed, using existing token." -ForegroundColor Yellow
        }
    }

    # Set MAXDOP if requested
    if ($MaxDop -ge 0) {
        Write-Host "  MAXDOP: $MaxDop (in CREATE VECTOR INDEX WITH clause)" -ForegroundColor DarkYellow
    }

    $logFile = Join-Path $scriptDir "index-$($db.Label -replace '[^a-zA-Z0-9]','_').log"
    $start = Get-Date

    $output = & $SqlSimPath -S $db.Server -d $db.Name -T $token -i $indexFile -v 2>&1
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
        Write-Host "  $($db.Label): INDEX CREATED" -ForegroundColor Green
        Write-Host "    Build time: $($buildSec)s ($([math]::Round($buildSec / 60.0, 1)) min)" -ForegroundColor Green
        Write-Host "    Index size: $($sizeMB) MB ($([math]::Round($sizeMB / 1024.0, 2)) GB)" -ForegroundColor Green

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
        Write-Host "  $($db.Label): FAILED (exit code $exitCode)" -ForegroundColor Red
        # Show last few lines of output for debugging
        $output | Select-Object -Last 10 | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }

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

    Write-Host "    Log: $logFile" -ForegroundColor DarkGray
}

# ── Summary ──
Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Benchmark Results"                           -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host (" {0,-25} {1,-50} {2,-15} {3,-12} {4}" -f "Build", "Server / Database", "Build Time", "Index Size", "Status")
Write-Host (" {0,-25} {1,-50} {2,-15} {3,-12} {4}" -f "-----", "------------------", "----------", "----------", "------")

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
    $oldTime = $results[0].BuildTimeSec
    $newTime = $results[1].BuildTimeSec
    if ($newTime -gt 0) {
        $speedup = [math]::Round($oldTime / $newTime, 1)
        Write-Host ""
        Write-Host " Speedup: ${speedup}x faster with new quantization" -ForegroundColor Cyan
    }
}

# ── Save results to JSON ──
$benchJson = @{
    benchmark = "Vector Index Build (DiskANN)"
    timestamp = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
    rowCount  = $RowCount
    maxDop    = if ($MaxDop -ge 0) { $MaxDop } else { "default" }
    vectorDim = 3072
    vectorType = "float16"
    results   = @()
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

$jsonPath = Join-Path $scriptDir "bench-results-$RowCount.json"
$benchJson | ConvertTo-Json -Depth 5 | Out-File -FilePath $jsonPath -Encoding UTF8
Write-Host ""
Write-Host "  Results saved: $jsonPath" -ForegroundColor Green

# ── Generate HTML chart ──
$jsonDataInline = $benchJson | ConvertTo-Json -Depth 5
$htmlPath = Join-Path $scriptDir "bench-results-$RowCount.html"

$htmlContent = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Vector Index Benchmark — DiskANN Build Comparison</title>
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

<h1>Vector Index Benchmark</h1>
<p class="subtitle">DiskANN index build on $($RowCount.ToString('N0')) vectors (3072-dim, float16) — Old Build vs. New Quantization</p>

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
      <tr><th>Build</th><th>Server</th><th>Database</th><th>Build Time</th><th>Index Size</th><th>Status</th></tr>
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
  card.innerHTML = '<div class="card-label">Speedup</div>' +
    '<div class="card-value speedup">' + data.speedup + '<span class="card-unit">x faster</span></div>' +
    '<div style="margin-top:8px; color:#8b949e; font-size:13px">New quantization improvement</div>';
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
Write-Host ""
Write-Host "  Chart page:  $htmlPath" -ForegroundColor Green
Write-Host ""
Write-Host "  Open in browser: start `"$htmlPath`"" -ForegroundColor DarkGray
Write-Host ""
