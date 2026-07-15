<#
.SYNOPSIS
    Idempotent setup for Demo 3 (Vector Search + AI Scoring) on any server/database.

.DESCRIPTION
    Runs all prerequisite and setup scripts in order to prepare a ZavaLending database
    for Demo 3. Safe to re-run — all scripts use IF EXISTS/IF NOT EXISTS guards.

    Steps:
      1. Add LoanNarrative column to LoanHistory (from demo2 scripts)
      2. Create credential, external model, embeddings table, generate embeddings (~20 min)
      3. Fix LoanNarrativeEmbeddings PK to INT (required for DiskANN vector index)
      4. Create DiskANN vector index
      5. Create hybrid search procedures
      6. Create AI loan scoring procedure

    Prerequisites:
      - Azure CLI logged in (az account get-access-token)
      - sqlsim.exe built
      - AI Services resource with text-embedding-3-large + Phi-4 deployed
      - Database already has base tables from demo2 setup (01-setup, step6-load-data)

.PARAMETER Server
    Azure SQL server FQDN (e.g., zavafinsqlserver.database.windows.net).

.PARAMETER Database
    Database name (e.g., zavalending).

.PARAMETER StartFrom
    Start from this step number (default: 1). Use to resume after a failure.

.PARAMETER StopAfter
    Stop after this step number (default: 6).

.EXAMPLE
    .\setup-demo3.ps1 -Server zavafinsqlserver.database.windows.net -Database zavalending
    .\setup-demo3.ps1 -Server zavafinsqlserver.database.windows.net -Database zavalending -StartFrom 3
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$Server,

    [Parameter(Mandatory = $true)]
    [string]$Database,

    [int]$StartFrom = 1,
    [int]$StopAfter = 6,

    [string]$SqlSimPath = $(if ($env:SQLSIM_PATH) { $env:SQLSIM_PATH } else { 'sqlsim.exe' })
)

$ErrorActionPreference = "Continue"
$demo3Scripts = $PSScriptRoot
# Schema/narrative scripts live in hyperscale/schema (one level up from scripts/)
$demo2Scripts = Join-Path (Split-Path -Parent $PSScriptRoot) "schema"

# ── Validate ──
if (-not (Test-Path $SqlSimPath)) {
    Write-Host "ERROR: sqlsim.exe not found at $SqlSimPath" -ForegroundColor Red
    exit 1
}

# ── Token ──
Write-Host ""
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host " Demo 3 Setup: Vector Search + AI Scoring"    -ForegroundColor Cyan
Write-Host " Server:   $Server"                           -ForegroundColor Cyan
Write-Host " Database: $Database"                         -ForegroundColor Cyan
Write-Host " Range:    Steps $StartFrom - $StopAfter"     -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host ""

function Get-SqlToken {
    $t = (az account get-access-token --resource https://database.windows.net/ --query accessToken -o tsv)
    if ($LASTEXITCODE -ne 0 -or -not $t) {
        Write-Host "ERROR: Failed to get Azure token. Run 'az login' first." -ForegroundColor Red
        exit 1
    }
    return $t
}

function Run-SqlScript {
    param([string]$Path, [string]$StepName, [string]$Token)
    
    if (-not (Test-Path $Path)) {
        Write-Host "  NOT FOUND: $Path" -ForegroundColor Red
        return $false
    }
    
    Write-Host "  Running: $(Split-Path -Leaf $Path)" -ForegroundColor Gray
    $start = Get-Date
    & $SqlSimPath -S $Server -d $Database -T $Token -i $Path -v
    $code = $LASTEXITCODE
    $dur = (Get-Date) - $start
    $durStr = if ($dur.TotalMinutes -ge 1) { "{0:N1} min" -f $dur.TotalMinutes } else { "{0:N1}s" -f $dur.TotalSeconds }
    
    if ($code -eq 0) {
        Write-Host "  PASSED ($durStr)" -ForegroundColor Green
        return $true
    } else {
        Write-Host "  FAILED (exit code $code, $durStr)" -ForegroundColor Red
        return $false
    }
}

# ── Step definitions ──
$steps = @(
    @{ Number = 1; Name = "Add LoanNarrative column" }
    @{ Number = 2; Name = "Embeddings setup (~20 min)" }
    @{ Number = 3; Name = "Fix PK for vector index" }
    @{ Number = 4; Name = "Create DiskANN vector index" }
    @{ Number = 5; Name = "Create hybrid search procs" }
    @{ Number = 6; Name = "Create AI scoring proc" }
)

$token = Get-SqlToken
$overallStart = Get-Date
$failed = $false

foreach ($step in $steps) {
    if ($step.Number -lt $StartFrom -or $step.Number -gt $StopAfter) { continue }
    
    Write-Host ""
    Write-Host "[Step $($step.Number)/6] $($step.Name)" -ForegroundColor White
    Write-Host ("-" * 50) -ForegroundColor DarkGray

    switch ($step.Number) {
        1 {
            # Add LoanNarrative column (from demo2 scripts)
            $script = Join-Path $demo2Scripts "03-add-loan-narratives.sql"
            if (-not (Run-SqlScript -Path $script -StepName $step.Name -Token $token)) {
                $failed = $true; break
            }
        }
        2 {
            # Refresh token before long-running step
            $token = Get-SqlToken
            Write-Host "  NOTE: Embedding generation takes ~20 minutes" -ForegroundColor Yellow
            $script = Join-Path $demo3Scripts "02-embeddings-setup.sql"
            if (-not (Run-SqlScript -Path $script -StepName $step.Name -Token $token)) {
                $failed = $true; break
            }
        }
        3 {
            # Fix PK from BIGINT to INT (DiskANN requires 4-byte INT PK)
            # Refresh token after embeddings
            $token = Get-SqlToken
            Write-Host "  Fixing LoanNarrativeEmbeddings PK to INT..." -ForegroundColor Gray
            $fixSql = @"
-- Idempotent: only fix if LoanId is still BIGINT
IF EXISTS (
    SELECT 1 FROM sys.columns c
    WHERE c.object_id = OBJECT_ID('dbo.LoanNarrativeEmbeddings')
      AND c.name = 'LoanId'
      AND TYPE_NAME(c.user_type_id) = 'bigint'
)
BEGIN
    -- Drop FK
    DECLARE @fk NVARCHAR(256) = (SELECT TOP 1 name FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID('LoanNarrativeEmbeddings'));
    IF @fk IS NOT NULL EXEC('ALTER TABLE dbo.LoanNarrativeEmbeddings DROP CONSTRAINT ' + @fk);
    
    -- Drop PK
    DECLARE @pk NVARCHAR(256) = (SELECT TOP 1 name FROM sys.key_constraints WHERE parent_object_id = OBJECT_ID('LoanNarrativeEmbeddings') AND type = 'PK');
    IF @pk IS NOT NULL EXEC('ALTER TABLE dbo.LoanNarrativeEmbeddings DROP CONSTRAINT ' + @pk);
    
    -- Alter to INT
    ALTER TABLE dbo.LoanNarrativeEmbeddings ALTER COLUMN LoanId INT NOT NULL;
    
    -- Recreate PK
    ALTER TABLE dbo.LoanNarrativeEmbeddings ADD CONSTRAINT PK_LoanNarrativeEmbeddings PRIMARY KEY CLUSTERED (LoanId);
    
    PRINT 'LoanId converted from BIGINT to INT.';
END
ELSE
BEGIN
    PRINT 'LoanId is already INT — no change needed.';
END
"@
            $tmpFile = Join-Path $env:TEMP "fix-pk-demo3.sql"
            $fixSql | Set-Content $tmpFile -Encoding UTF8
            if (-not (Run-SqlScript -Path $tmpFile -StepName $step.Name -Token $token)) {
                $failed = $true; break
            }
            Remove-Item $tmpFile -ErrorAction SilentlyContinue
        }
        4 {
            $script = Join-Path $demo3Scripts "03-vector-index-setup.sql"
            if (-not (Run-SqlScript -Path $script -StepName $step.Name -Token $token)) {
                $failed = $true; break
            }
        }
        5 {
            $script = Join-Path $demo3Scripts "04-hybrid-search-procedure.sql"
            if (-not (Run-SqlScript -Path $script -StepName $step.Name -Token $token)) {
                $failed = $true; break
            }
        }
        6 {
            $script = Join-Path $demo3Scripts "09-ai-loan-scoring.sql"
            # This may fail on the test execution (FK data issue) but proc creation succeeds
            Run-SqlScript -Path $script -StepName $step.Name -Token $token | Out-Null
            Write-Host "  NOTE: Test execution may fail (FK data) — proc is created regardless" -ForegroundColor Yellow
        }
    }
    
    if ($failed) {
        Write-Host ""
        Write-Host "Setup stopped at step $($step.Number). Fix the issue and re-run with -StartFrom $($step.Number)" -ForegroundColor Red
        break
    }
}

$overallEnd = Get-Date
$totalDur = $overallEnd - $overallStart
$totalStr = if ($totalDur.TotalMinutes -ge 1) { "{0:N1} min" -f $totalDur.TotalMinutes } else { "{0:N1}s" -f $totalDur.TotalSeconds }

Write-Host ""
Write-Host "=============================================" -ForegroundColor Cyan
if ($failed) {
    Write-Host " Setup INCOMPLETE — see errors above"       -ForegroundColor Red
} else {
    Write-Host " Setup COMPLETE"                            -ForegroundColor Green
}
Write-Host " Total time: $totalStr"                        -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host ""
