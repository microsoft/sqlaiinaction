<#
.SYNOPSIS
    Deploys the ZavaClinIQ database from scratch by running the numbered build
    scripts in dependency order via sqlcmd.

.DESCRIPTION
    Runs build/*.sql against SQL Server 2025. Scripts 00-01 run against master
    (create the database); 02+ run against zavacliniq. Each script carries its
    own USE statement, so -d is passed only to match the script's "Run against:"
    header.

    Uses `sqlcmd -I` because QUOTED_IDENTIFIER must be ON for the JSON CHECK
    constraints (02_schema.sql) and CREATE VECTOR INDEX (06_create_vector_index.sql);
    sqlcmd defaults QUOTED_IDENTIFIER OFF. `-b` makes sqlcmd return a non-zero
    exit code on error so the deployment stops at the first failure.

    NOTE: 05_generate_embeddings.sql calls Foundry Local via AI_GENERATE_EMBEDDINGS.
    Foundry Local (qwen3-embedding) must be running and reachable through the
    Caddy HTTPS proxy before you run this.

    The demo scripts (08_example_vector_search.sql, 10_care_plan_prompt.sql) and
    the archive utility (11_patient_care_plan_archive.sql) are intentionally
    excluded — they are run interactively, not as part of deployment.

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

# Ordered build set. 08 & 10 are demo scripts; 11 is a utility — excluded.
$steps = @(
    @{ Db = 'master';     File = '00_prereqs.sql' }
    @{ Db = 'master';     File = '01_database.sql' }
    @{ Db = 'zavacliniq'; File = '02_schema.sql' }
    @{ Db = 'zavacliniq'; File = '03_seeddata.sql' }
    @{ Db = 'zavacliniq'; File = '04_ai_model.sql' }
    @{ Db = 'zavacliniq'; File = '05_generate_embeddings.sql' }   # calls Foundry Local
    @{ Db = 'zavacliniq'; File = '06_create_vector_index.sql' }
    @{ Db = 'zavacliniq'; File = '07_create_proc_for_vector_search.sql' }
    @{ Db = 'zavacliniq'; File = '09_ai_agent_care_plan.sql' }
    @{ Db = 'zavacliniq'; File = '12_add_clinics.sql' }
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
