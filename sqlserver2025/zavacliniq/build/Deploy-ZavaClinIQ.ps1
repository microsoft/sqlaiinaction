<#
.SYNOPSIS
    Deploys the ZavaClinIQ database from scratch by running the numbered build
    scripts in dependency order via sqlcmd.

.DESCRIPTION
    Runs build/*.sql against SQL Server 2025. Scripts 00-01 run against master
    (00 = server prereqs, 01 = CREATE DATABASE). Scripts 02+ carry NO USE
    statement, so -d sets the database context — this keeps them Azure SQL
    Database compatible (Azure SQL does not support USE to switch databases).
    In SSMS you must set the database dropdown yourself before running 02+.

    Uses `sqlcmd -I` because QUOTED_IDENTIFIER must be ON for the JSON CHECK
    constraints (02_schema.sql) and CREATE VECTOR INDEX (06_create_vector_index.sql);
    sqlcmd defaults QUOTED_IDENTIFIER OFF. `-b` makes sqlcmd return a non-zero
    exit code on error so the deployment stops at the first failure.

    NOTE: 05_generate_embeddings.sql calls Foundry Local via AI_GENERATE_EMBEDDINGS.
    Foundry Local (qwen3-embedding) must be running and reachable through the
    Caddy HTTPS proxy before you run this.

    The final script, 10_verify.sql, is a read-only gate that asserts every
    object and seed set exists; it RAISERRORs (sev 16) so -b stops the deploy
    on any failure.

.PARAMETER Server
    SQL Server instance to deploy to. Default: localhost.

.EXAMPLE
    ./Deploy-ZavaClinIQ.ps1
    Deploys against localhost using Windows authentication.

.EXAMPLE
    ./Deploy-ZavaClinIQ.ps1 -Server 'myhost,1433'
#>
[CmdletBinding()]
param(
    [string]$Server = 'localhost'
)

$ErrorActionPreference = 'Stop'

if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue)) {
    throw "sqlcmd was not found on PATH. Install the go-sqlcmd (SqlCmd) utility first."
}

$scriptDir = $PSScriptRoot

# Ordered build set — 00-09 build objects/seed data; 10 verifies the result.
$steps = @(
    @{ Db = 'master';     File = '00_prereqs.sql' }
    @{ Db = 'master';     File = '01_database.sql' }
    @{ Db = 'zavacliniq'; File = '02_schema.sql' }
    @{ Db = 'zavacliniq'; File = '03_seeddata.sql' }
    @{ Db = 'zavacliniq'; File = '04_ai_model.sql' }
    @{ Db = 'zavacliniq'; File = '05_generate_embeddings.sql' }   # calls Foundry Local
    @{ Db = 'zavacliniq'; File = '06_create_vector_index.sql' }
    @{ Db = 'zavacliniq'; File = '07_create_proc_for_vector_search.sql' }
    @{ Db = 'zavacliniq'; File = '08_ai_agent_care_plan.sql' }
    @{ Db = 'zavacliniq'; File = '09_add_clinics.sql' }
    @{ Db = 'zavacliniq'; File = '10_verify.sql' }               # read-only post-deploy gate
)

$total = $steps.Count
for ($i = 0; $i -lt $total; $i++) {
    $step = $steps[$i]
    $path = Join-Path $scriptDir $step.File
    if (-not (Test-Path $path)) { throw "Missing build script: $path" }

    Write-Host ("[{0}/{1}] {2}  ->  {3}" -f ($i + 1), $total, $step.File, $step.Db) -ForegroundColor Cyan
    & sqlcmd -S $Server -d $step.Db -E -I -b -i $path
    if ($LASTEXITCODE -ne 0) {
        throw "sqlcmd failed on $($step.File) (exit code $LASTEXITCODE). Deployment stopped."
    }
}

Write-Host "ZavaClinIQ deployed successfully." -ForegroundColor Green
