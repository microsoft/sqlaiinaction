<#
.SYNOPSIS
    Runs all Demo 3 (Vector Search + AI Scoring) SQL scripts in order using sqlsim.

.DESCRIPTION
    Executes the Demo 3 scripts against Azure SQL Database using Azure token authentication.
    Some scripts target the primary, others target the named replica.

    Scripts:
      01 - Full-text search limitations               → Primary
      02 - Embeddings setup (100 rows, ~20min)         → Primary
      03 - DiskANN vector index + quick test            → Primary
      04 - Hybrid search procedure (VECTOR_SEARCH)     → Primary
      05 - FTS vs Vector Search comparison             → Primary
      06 - Legacy vs WITH APPROXIMATE comparison       → Primary
      07 - DML on vector-indexed tables                → Primary
      08 - Vector search on named replica              → Named Replica
      09 - AI loan scoring with Phi-4                  → Primary

    NOTE: Script 02 takes ~20 minutes due to rate-limited embedding generation
          (20 batches of 5 rows with 60s delays between each).

.PARAMETER ServerName
    The Azure SQL logical server (e.g., zavafinsql.database.windows.net).

.PARAMETER DatabaseName
    The primary database name (required).

.PARAMETER ReplicaDatabaseName
    The named replica database name (required). Used for script 07 (vector search on replica).

.PARAMETER StartFrom
    Start execution from this script number (default: 1). Useful for resuming after a failure.

.PARAMETER StopAfter
    Stop execution after this script number (default: 9). Useful for running a subset.

.PARAMETER SqlSimPath
    Path to sqlsim.exe (default: $env:SQLSIM_PATH, else 'sqlsim.exe' resolved from PATH).

.PARAMETER SkipReplica
    Skip all scripts that target the named replica.

.EXAMPLE
    # Run all scripts
    .\run-demo3.ps1 -ServerName zavafinsql.database.windows.net -DatabaseName zavalending -ReplicaDatabaseName zavalending_NamedReplica

    # Run only primary scripts (skip replica)
    .\run-demo3.ps1 -ServerName zavafinsql.database.windows.net -DatabaseName zavalending -ReplicaDatabaseName zavalending_NamedReplica -SkipReplica

    # Run scripts 05 through 06
    .\run-demo3.ps1 -ServerName zavafinsql.database.windows.net -DatabaseName zavalending -ReplicaDatabaseName zavalending_NamedReplica -StartFrom 5 -StopAfter 6

    # Run only script 02
    .\run-demo3.ps1 -ServerName zavafinsql.database.windows.net -DatabaseName zavalending -ReplicaDatabaseName zavalending_NamedReplica -StartFrom 2 -StopAfter 2
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$ServerName,

    [Parameter(Mandatory = $true)]
    [string]$DatabaseName,

    [Parameter(Mandatory = $true)]
    [string]$ReplicaDatabaseName,

    [int]$StartFrom = 1,

    [int]$StopAfter = 9,

    [string]$SqlSimPath = $(if ($env:SQLSIM_PATH) { $env:SQLSIM_PATH } else { 'sqlsim.exe' }),

    [switch]$SkipReplica
)

$ErrorActionPreference = "Continue"
$scriptDir = $PSScriptRoot

# ── Validate sqlsim exists ──
if (-not (Test-Path $SqlSimPath)) {
    Write-Host "ERROR: sqlsim.exe not found at $SqlSimPath" -ForegroundColor Red
    exit 1
}

# ── Acquire Azure access token ──
Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Demo 3: Vector Search + AI Scoring"         -ForegroundColor Cyan
Write-Host " Server:   $ServerName"                       -ForegroundColor Cyan
Write-Host " Primary:  $DatabaseName"                     -ForegroundColor Cyan
Write-Host " Replica:  $ReplicaDatabaseName"              -ForegroundColor Cyan
Write-Host " Range:    Scripts $StartFrom - $StopAfter"   -ForegroundColor Cyan
if ($SkipReplica) {
    Write-Host " Mode:     Primary only (replica skipped)" -ForegroundColor Yellow
}
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Acquiring Azure access token..." -ForegroundColor Yellow

try {
    $tokenObj = Get-AzAccessToken -ResourceUrl https://database.windows.net
    $token = $tokenObj.Token | ConvertFrom-SecureString -AsPlainText
    Write-Host "  Token acquired successfully." -ForegroundColor Green
}
catch {
    Write-Host "ERROR: Failed to acquire Azure access token. Run Connect-AzAccount first." -ForegroundColor Red
    Write-Host "  $_" -ForegroundColor Red
    exit 1
}

# ── Define script execution plan ──
# Target: "Primary" or "Replica"
$scripts = @(
    @{ Number = 1;  File = "01-fulltext-search-limitations.sql";   Target = "Primary";  Description = "Full-text search limitations" }
    @{ Number = 2;  File = "02-embeddings-setup.sql";              Target = "Primary";  Description = "Embeddings + table setup (~20 min)" }
    @{ Number = 3;  File = "03-vector-index-setup.sql";            Target = "Primary";  Description = "DiskANN vector index + quick test" }
    @{ Number = 4;  File = "04-hybrid-search-procedure.sql";       Target = "Primary";  Description = "Hybrid search proc (VECTOR_SEARCH)" }
    @{ Number = 5;  File = "05-fts-vs-vector.sql";                 Target = "Primary";  Description = "FTS vs Vector Search comparison" }
    @{ Number = 6;  File = "06-legacy-vs-approximate.sql";         Target = "Primary";  Description = "Legacy CTE vs WITH APPROXIMATE" }
    @{ Number = 7;  File = "07-vector-search-named-replica.sql";   Target = "Replica";  Description = "Vector search on named replica" }
    @{ Number = 8;  File = "08-vector-dml-new-data.sql";           Target = "Primary";  Description = "DML on vector-indexed tables" }
    @{ Number = 9;  File = "09-ai-loan-scoring.sql";               Target = "Primary";  Description = "AI loan scoring with Phi-4" }
)

# ── Execute scripts ──
$results = @()
$overallStart = Get-Date

foreach ($script in $scripts) {
    # Apply range filter
    if ($script.Number -lt $StartFrom -or $script.Number -gt $StopAfter) {
        continue
    }

    $filePath = Join-Path $scriptDir $script.File
    $stepNum = "{0:D2}" -f $script.Number

    # Determine target database
    if ($script.Target -eq "Replica") {
        $targetDB = $ReplicaDatabaseName
    }
    else {
        $targetDB = $DatabaseName
    }

    # Skip replica scripts if requested
    if ($script.Target -eq "Replica" -and $SkipReplica) {
        Write-Host ""
        Write-Host "[$stepNum] SKIPPED: $($script.File)" -ForegroundColor DarkYellow
        Write-Host "         (-SkipReplica specified)" -ForegroundColor DarkYellow
        $results += @{
            Number      = $stepNum
            File        = $script.File
            Target      = $script.Target
            Description = $script.Description
            Status      = "SKIPPED"
            Duration    = "-"
            ExitCode    = "-"
        }
        continue
    }

    if (-not (Test-Path $filePath)) {
        Write-Host ""
        Write-Host "[$stepNum] NOT FOUND: $filePath" -ForegroundColor Red
        $results += @{
            Number      = $stepNum
            File        = $script.File
            Target      = $script.Target
            Description = $script.Description
            Status      = "NOT FOUND"
            Duration    = "-"
            ExitCode    = "-"
        }
        continue
    }

    Write-Host ""
    Write-Host "[$stepNum] Running: $($script.File)" -ForegroundColor White
    Write-Host "         Target: $($script.Target) ($ServerName / $targetDB)" -ForegroundColor Gray
    Write-Host "         $($script.Description)" -ForegroundColor Gray

    if ($script.Number -eq 2) {
        Write-Host "         NOTE: This script takes ~20 minutes (embedding generation with rate limits)" -ForegroundColor Yellow
    }

    # Refresh token after script 02 (embeddings take ~20 min, token may expire)
    if ($script.Number -eq 3 -and $StartFrom -le 2) {
        Write-Host ""
        Write-Host "  Refreshing Azure access token (may have expired during embeddings)..." -ForegroundColor Yellow
        try {
            $tokenObj = Get-AzAccessToken -ResourceUrl https://database.windows.net
            $token = $tokenObj.Token | ConvertFrom-SecureString -AsPlainText
            Write-Host "  Token refreshed successfully." -ForegroundColor Green
        }
        catch {
            Write-Host "  WARNING: Token refresh failed. Continuing with existing token." -ForegroundColor Red
            Write-Host "  $_" -ForegroundColor Red
        }
    }

    $stepStart = Get-Date

    if ($script.Number -eq 5 -or $script.Number -eq 6) {
        # Capture output for JSON extraction (scripts 04 and 05)
        $rawOutput = @(& $SqlSimPath -S $ServerName -d $targetDB -T $token -i $filePath)
        $exitCode = $LASTEXITCODE
        $rawOutput | ForEach-Object { Write-Host $_ }
    } else {
        & $SqlSimPath -S $ServerName -d $targetDB -T $token -i $filePath
        $exitCode = $LASTEXITCODE
    }

    $stepEnd = Get-Date
    $duration = $stepEnd - $stepStart

    $durationStr = if ($duration.TotalMinutes -ge 1) {
        "{0:N1} min" -f $duration.TotalMinutes
    }
    else {
        "{0:N1}s" -f $duration.TotalSeconds
    }

    if ($exitCode -eq 0) {
        Write-Host "         PASSED ($durationStr)" -ForegroundColor Green
        $status = "PASSED"
    }
    else {
        Write-Host "         FAILED (exit code $exitCode, $durationStr)" -ForegroundColor Red
        $status = "FAILED"
    }

    $results += @{
        Number      = $stepNum
        File        = $script.File
        Target      = $script.Target
        Description = $script.Description
        Status      = $status
        Duration    = $durationStr
        ExitCode    = $exitCode
    }

    if ($status -eq "FAILED") {
        Write-Host ""
        Write-Host "         Stopping on first error." -ForegroundColor Yellow
        break
    }

    # Extract JSON for scripts 04 and 05
    if (($script.Number -eq 5 -or $script.Number -eq 6) -and $status -eq "PASSED") {
        $jsonBaseName = if ($script.Number -eq 5) { "05-fts-vs-vector" } else { "06-legacy-vs-approximate" }
        $jsonPath = Join-Path $scriptDir "$jsonBaseName.json"
        $htmlPath = Join-Path $scriptDir "$jsonBaseName.html"
        $inJson = $false
        $jsonLines = @()
        $skipHeader = $true
        foreach ($line in $rawOutput) {
            # Strip sqlsim timestamp prefix (e.g., "2026-02-27 09:15:26.471 | ")
            $content = $line
            if ($content -match '^\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}\.\d+\s*\|\s*(.*)$') {
                $content = $Matches[1]
            }
            if ($content -match '---JSON_BEGIN---') { $inJson = $true; $skipHeader = $true; continue }
            if ($content -match '---JSON_END---') { $inJson = $false; continue }
            if ($inJson) {
                if ($content.Trim().Length -eq 0) { continue }
                if ($content -match '^\(\d+ row') { continue }
                if ($skipHeader -and $content.Trim() -notmatch '^\{') { continue }
                $skipHeader = $false
                $jsonLines += $content.Trim()
            }
        }
        if ($jsonLines.Count -gt 0) {
            $rawJson = $jsonLines -join ''
            try {
                $prettyJson = $rawJson | ConvertFrom-Json | ConvertTo-Json -Depth 20
            } catch {
                $prettyJson = $rawJson
            }
            $prettyJson | Set-Content -Path $jsonPath -Encoding UTF8
            Write-Host "         JSON saved: $jsonPath" -ForegroundColor Cyan

            # Generate HTML viewer
            if ($script.Number -eq 5) {
                $htmlContent = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<title>Demo 3 - FTS vs Vector Search</title>
<style>
  body { font-family: 'Segoe UI', sans-serif; background: #1e1e1e; color: #d4d4d4; margin: 0; padding: 16px; font-size: 13px; }
  h1 { color: #569cd6; margin-bottom: 4px; font-size: 20px; }
  .meta { color: #808080; font-size: 11px; margin-bottom: 16px; }
  h2 { color: #4ec9b0; border-bottom: 1px solid #333; padding-bottom: 4px; font-size: 16px; }
  .prompt { background: #2d2d2d; border-left: 3px solid #569cd6; padding: 6px 12px; margin: 6px 0 10px; font-style: italic; color: #ce9178; font-size: 12px; }
  .summary-box { display: flex; gap: 12px; flex-wrap: wrap; margin: 8px 0 16px; }
  .stat { background: #2d2d2d; border-radius: 6px; padding: 8px 14px; text-align: center; min-width: 80px; }
  .stat .num { font-size: 20px; font-weight: bold; color: #4ec9b0; }
  .stat .zero { font-size: 20px; font-weight: bold; color: #f44747; }
  .stat .label { font-size: 10px; color: #808080; }
  table { border-collapse: collapse; width: 100%; margin: 6px 0 14px; font-size: 11px; }
  th { background: #264f78; color: #fff; padding: 5px 8px; text-align: left; position: sticky; top: 0; font-size: 11px; }
  td { padding: 4px 8px; border-bottom: 1px solid #333; }
  tr:hover { background: #2a2d2e; }
  .vector-only { color: #c586c0; }
  .both { color: #4ec9b0; font-weight: bold; }
  .dist { font-family: 'Cascadia Code', monospace; color: #b5cea8; }
  .narrative { color: #808080; font-size: 11px; max-width: 400px; }
  .callout { background: #2d2d2d; border-left: 3px solid #4ec9b0; padding: 8px 14px; margin: 12px 0; color: #d4d4d4; font-size: 12px; }
</style>
</head>
<body>
<h1>Full-Text Search vs Vector Search</h1>
<div class="meta" id="meta"></div>
<div id="content"></div>
<script>
const data = JSONPLACEHOLDER;
document.getElementById('meta').textContent = 'Source: ' + data.source + ' | Generated: ' + data.generatedAt;
const c = document.getElementById('content'), s = data.summary;
c.innerHTML = '<h2>' + data.title + '</h2>' +
  '<div class="prompt">"' + data.prompt + '"</div>' +
  '<div class="callout">Step 1 ran this exact prompt through Full-Text Search and got <strong>0 rows</strong>.<br>Now vector search finds <strong>' + s.VectorCount + ' semantically relevant loans</strong> — it understands the meaning, not just keywords.</div>' +
  '<div class="summary-box">' +
  '<div class="stat"><div class="' + (s.FTSCount === 0 ? 'zero' : 'num') + '">' + s.FTSCount + '</div><div class="label">Full-Text</div></div>' +
  '<div class="stat"><div class="num">' + s.VectorCount + '</div><div class="label">Vector</div></div>' +
  '<div class="stat"><div class="num">' + s.OverlapCount + '</div><div class="label">Overlap</div></div>' +
  '</div><table><tr><th>LoanId</th><th>Type</th><th>Score</th><th>Outcome</th><th>Found By</th><th>Distance</th><th>Narrative</th></tr>' +
  data.results.map(function(r) {
    var fc = r.FoundBy === 'BOTH' ? 'both' : 'vector-only';
    return '<tr><td>' + r.LoanId + '</td><td>' + r.LoanType + '</td><td>' + r.CreditScore + '</td><td>' + r.LoanOutcome + '</td><td class="' + fc + '">' + r.FoundBy + '</td><td class="dist">' + r.Distance + '</td><td class="narrative">' + r.NarrativePreview + '</td></tr>';
  }).join('') + '</table>';
</script>
</body>
</html>
"@
            } else {
                $htmlContent = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<title>Demo 3 - Legacy vs WITH APPROXIMATE</title>
<style>
  body { font-family: 'Segoe UI', sans-serif; background: #1e1e1e; color: #d4d4d4; margin: 0; padding: 16px; font-size: 13px; }
  h1 { color: #569cd6; margin-bottom: 4px; font-size: 20px; }
  .meta { color: #808080; font-size: 11px; margin-bottom: 16px; }
  h2 { color: #4ec9b0; border-bottom: 1px solid #333; padding-bottom: 4px; font-size: 16px; }
  .prompt { background: #2d2d2d; border-left: 3px solid #569cd6; padding: 6px 12px; margin: 6px 0 10px; font-style: italic; color: #ce9178; font-size: 12px; }
  .filter { background: #2d2d2d; border-left: 3px solid #dcdcaa; padding: 6px 12px; margin: 4px 0 10px; font-family: 'Cascadia Code', monospace; font-size: 11px; color: #dcdcaa; }
  .summary-box { display: flex; gap: 12px; flex-wrap: wrap; margin: 8px 0 16px; }
  .stat { background: #2d2d2d; border-radius: 6px; padding: 8px 14px; text-align: center; min-width: 80px; }
  .stat .num { font-size: 20px; font-weight: bold; }
  .stat .label { font-size: 10px; color: #808080; }
  table { border-collapse: collapse; width: 100%; margin: 6px 0 14px; font-size: 11px; }
  th { background: #264f78; color: #fff; padding: 5px 8px; text-align: left; position: sticky; top: 0; font-size: 11px; }
  td { padding: 4px 8px; border-bottom: 1px solid #333; }
  tr:hover { background: #2a2d2e; }
  .pass { color: #6a9955; font-weight: bold; }
  .filtered { color: #f44747; font-weight: bold; }
  .dist { font-family: 'Cascadia Code', monospace; color: #b5cea8; }
  .narrative { color: #808080; font-size: 11px; max-width: 400px; }
  .side-by-side { display: flex; gap: 16px; }
  .side-by-side > div { flex: 1; }
  .legacy-label { color: #f44747; font-size: 14px; }
  .approx-label { color: #6a9955; font-size: 14px; }
  .callout { background: #2d2d2d; border-left: 3px solid #dcdcaa; padding: 8px 14px; margin: 12px 0; color: #d4d4d4; font-size: 12px; }
</style>
</head>
<body>
<h1>Legacy CTE Post-filtering vs WITH APPROXIMATE</h1>
<div class="meta" id="meta"></div>
<div id="content"></div>
<script>
const data = JSONPLACEHOLDER;
document.getElementById('meta').textContent = 'Source: ' + data.source + ' | Generated: ' + data.generatedAt;
const c = document.getElementById('content'), s = data.summary;
function rt(rows) {
  return '<table><tr><th>LoanId</th><th>Type</th><th>Score</th><th>Outcome</th><th>Distance</th><th>Result</th><th>Narrative</th></tr>' +
    rows.map(function(r) {
      return '<tr><td>' + r.LoanId + '</td><td>' + r.LoanType + '</td><td>' + r.CreditScore + '</td><td>' + r.LoanOutcome + '</td><td class="dist">' + r.Distance + '</td><td class="' + (r.FilterResult === 'PASS' ? 'pass' : 'filtered') + '">' + r.FilterResult + '</td><td class="narrative">' + r.NarrativePreview + '</td></tr>';
    }).join('') + '</table>';
}
c.innerHTML = '<h2>' + data.title + '</h2>' +
  '<div class="prompt">"' + data.prompt + '"</div>' +
  '<div class="filter">WHERE ' + data.filter + '</div>' +
  '<div class="callout">Legacy fetches the 5 nearest vectors ignoring filters, then throws away non-matching rows.<br><strong>WITH APPROXIMATE</strong> keeps traversing the DiskANN graph until it finds 5 rows that satisfy ALL predicates.</div>' +
  '<div class="summary-box">' +
  '<div class="stat"><div class="num" style="color:#f44747">' + s.legacyPassed + '/' + s.legacyTotal + '</div><div class="label">Legacy Qualifying</div></div>' +
  '<div class="stat"><div class="num" style="color:#f44747">' + s.legacyFiltered + '</div><div class="label">Legacy Filtered Out</div></div>' +
  '<div class="stat"><div class="num" style="color:#6a9955">' + s.approximateTotal + '/' + s.approximateTotal + '</div><div class="label">Approximate Qualifying</div></div>' +
  '</div><div class="side-by-side"><div><h3 class="legacy-label">Legacy (CTE Post-filter) \u2014 find 5 nearest, THEN filter</h3>' +
  rt(data.legacyResults) + '</div><div><h3 class="approx-label">WITH APPROXIMATE \u2014 filter DURING DiskANN traversal</h3>' +
  rt(data.approximateResults) + '</div></div>';
</script>
</body>
</html>
"@
            }

            # Embed JSON into HTML
            $jsonForHtml = $rawJson -replace '\\', '\\\\' -replace "'", "\\\'"
            $htmlContent = $htmlContent -replace 'JSONPLACEHOLDER', $rawJson
            $htmlContent | Set-Content -Path $htmlPath -Encoding UTF8
            Write-Host "         HTML saved: $htmlPath" -ForegroundColor Cyan
        }
    }
}

$overallEnd = Get-Date
$totalDuration = $overallEnd - $overallStart

# ── Summary ──
Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Demo 3 Execution Summary"                    -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""

$passed  = @($results | Where-Object { $_.Status -eq "PASSED" }).Count
$failed  = @($results | Where-Object { $_.Status -eq "FAILED" }).Count
$skipped = @($results | Where-Object { $_.Status -eq "SKIPPED" }).Count

Write-Host (" {0,-6} {1,-45} {2,-9} {3,-10} {4,-10}" -f "Step", "Script", "Target", "Status", "Time")
Write-Host (" {0,-6} {1,-45} {2,-9} {3,-10} {4,-10}" -f "----", "------", "------", "------", "----")

foreach ($r in $results) {
    $color = switch ($r.Status) {
        "PASSED"  { "Green" }
        "FAILED"  { "Red" }
        "SKIPPED" { "DarkYellow" }
        default   { "Gray" }
    }
    Write-Host (" {0,-6} {1,-45} {2,-9} {3,-10} {4,-10}" -f $r.Number, $r.File, $r.Target, $r.Status, $r.Duration) -ForegroundColor $color
}

Write-Host ""

$totalStr = if ($totalDuration.TotalMinutes -ge 1) {
    "{0:N1} minutes" -f $totalDuration.TotalMinutes
}
else {
    "{0:N1} seconds" -f $totalDuration.TotalSeconds
}

Write-Host " Total: $($results.Count) scripts | Passed: $passed | Failed: $failed | Skipped: $skipped" -ForegroundColor White
Write-Host " Total time: $totalStr" -ForegroundColor White
Write-Host ""

if ($failed -gt 0) {
    Write-Host " RESULT: SOME SCRIPTS FAILED" -ForegroundColor Red
    Write-Host " Re-run from the failed script: -StartFrom <number>" -ForegroundColor Yellow
    exit 1
}
else {
    Write-Host " RESULT: ALL SCRIPTS PASSED" -ForegroundColor Green
    exit 0
}
