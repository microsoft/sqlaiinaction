<#
.SYNOPSIS
    Deploys the ZavaHospital database from scratch by running the numbered
    build/sql scripts in dependency order via sqlcmd.

.DESCRIPTION
    Runs build/sql/*.sql against SQL Server 2025. Scripts 00-01 run against
    master (00 = server config: enables 'external rest endpoint enabled';
    01 = CREATE DATABASE). Every later script carries NO USE statement, so -d
    sets the database context — this keeps them Azure SQL Database compatible
    (Azure SQL does not support USE to switch databases).
    In SSMS you must set the database dropdown yourself before running 02+.

    Uses `sqlcmd -I` because QUOTED_IDENTIFIER must be ON for CREATE VECTOR INDEX
    (09_create_vector_index.sql, 13_create_notes_vector_index.sql) and the JSON
    handling in the clinical-recommendation proc; sqlcmd defaults
    QUOTED_IDENTIFIER OFF. `-b` makes sqlcmd return a non-zero exit code on error
    so the deployment stops at the first failure.

    05_dbcreds.sql creates the database master key. Its password is passed via
    sqlcmd -v MasterKeyPassword=... (see -MasterKeyPassword parameter).

    NIM DEPENDENCY: 06_ai_model.sql registers the EXTERNAL MODEL that points at
    NVIDIA NIM embeddings on AKS (https://nim-aks.local/v1/embeddings), and
    08_genembeddings.sql + 12_embeddingtable.sql call it via AI_GENERATE_EMBEDDINGS.
    Before running this script the AKS NIM endpoint must be reachable
    (build/nvidianim/) AND its self-signed TLS cert (CN=nim-aks.local) must be
    trusted by the SQL Server host — otherwise those two steps fail.

    The final script, 15_verify.sql, is a read-only gate that asserts every
    object and seed set exists; it RAISERRORs (sev 16) so -b stops the deploy on
    any failure. The Azure-only credential script (zavaces.sql) is not part of
    the numbered set — run it interactively when targeting Azure SQL.

.PARAMETER Server
    SQL Server instance to deploy to. Default: localhost.

.PARAMETER MasterKeyPassword
    Password used for CREATE MASTER KEY in 05_dbcreds.sql.

.EXAMPLE
    ./Deploy-ZavaHospital.ps1
    Deploys against localhost using Windows authentication.

.EXAMPLE
    ./Deploy-ZavaHospital.ps1 -Server 'myhost,1433' -MasterKeyPassword 'S0me-Strong-P@ss'
#>
[CmdletBinding()]
param(
    [string]$Server = 'localhost',
    [string]$MasterKeyPassword = 'ZavaH0sp!tal-Demo-MasterKey'
)

$ErrorActionPreference = 'Stop'

if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue)) {
    throw "sqlcmd was not found on PATH. Install the go-sqlcmd (SqlCmd) utility first."
}

$scriptDir = Join-Path $PSScriptRoot 'sql'

# Ordered build set — every script builds objects/seed data (00-14), then
# 15_verify asserts the result. zavaces.sql is Azure-only and not in the set.
# 00_prereqs (server config) and 01_database run against master; 02_schema
# onward run against zavahospital.
$steps = @(
    @{ Db = 'master';       File = '00_prereqs.sql' }              # enable external REST endpoint
    @{ Db = 'master';       File = '01_database.sql' }              # CREATE DATABASE + db-scoped config
    @{ Db = 'zavahospital'; File = '02_schema.sql' }
    @{ Db = 'zavahospital'; File = '03_seeding.sql' }
    @{ Db = 'zavahospital'; File = '04_procs.sql' }
    @{ Db = 'zavahospital'; File = '05_dbcreds.sql' }              # creates master key
    @{ Db = 'zavahospital'; File = '06_ai_model.sql' }             # registers NIM external model
    @{ Db = 'zavahospital'; File = '07_embedding_table.sql' }
    @{ Db = 'zavahospital'; File = '08_genembeddings.sql' }        # calls NIM on AKS
    @{ Db = 'zavahospital'; File = '09_create_vector_index.sql' }
    @{ Db = 'zavahospital'; File = '10_find_similar_cases.sql' }
    @{ Db = 'zavahospital'; File = '11_clinical_recommendation.sql' }
    @{ Db = 'zavahospital'; File = '12_embeddingtable.sql' }       # calls NIM on AKS
    @{ Db = 'zavahospital'; File = '13_create_notes_vector_index.sql' }
    @{ Db = 'zavahospital'; File = '14_search_doctor_notes.sql' }
    @{ Db = 'zavahospital'; File = '15_verify.sql' }               # read-only post-deploy gate
)

$total = $steps.Count
for ($i = 0; $i -lt $total; $i++) {
    $step = $steps[$i]
    $path = Join-Path $scriptDir $step.File
    if (-not (Test-Path $path)) { throw "Missing build script: $path" }

    Write-Host ("[{0}/{1}] {2}  ->  {3}" -f ($i + 1), $total, $step.File, $step.Db) -ForegroundColor Cyan
    & sqlcmd -S $Server -d $step.Db -E -I -b -i $path -v MasterKeyPassword="$MasterKeyPassword"
    if ($LASTEXITCODE -ne 0) {
        throw "sqlcmd failed on $($step.File) (exit code $LASTEXITCODE). Deployment stopped."
    }
}

Write-Host "ZavaHospital deployed successfully." -ForegroundColor Green
