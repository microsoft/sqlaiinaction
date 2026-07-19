<#
.SYNOPSIS
    Deploys the base ZavaLendingDB schema + seed data into an existing Azure SQL Hyperscale
    database, using sqlcmd (no sqlsim dependency).

.DESCRIPTION
    Runs 01-setup-zava-lending-db.sql against the target database. That script is idempotent
    (drops + recreates the four base tables + the LoanDecisionAudit ledger) and seeds:
      - dbo.Applicants       (1,000 rows)
      - dbo.LoanHistory      (1,000 rows: 100 curated + 900 generated)
      - dbo.LoanApplications (the pending Vandelay application, ApplicationId 1)
      - dbo.LoanDecisions    (empty — filled by the Act 3 scoring demo)

    Prerequisite: the Hyperscale server + database already exist (see Provision-Hyperscale.ps1).
    After this runs, deploy the AI objects from ..\ in order: 00-add-loan-narratives.sql,
    01-embeddings-setup.sql, 02-vector-index.sql, 03-hybrid-search-procedure.sql,
    04-loan-scoring.sql.

    Authenticates with Microsoft Entra ID by default (-AuthMethod ActiveDirectoryDefault,
    reusing your `az login`); Interactive/DeviceCode and classic SqlPassword are selectable
    via -AuthMethod. Requires go-sqlcmd (winget install sqlcmd) — the classic ODBC sqlcmd
    can't do Entra --authentication-method. Uses `sqlcmd -N -I -b -l 30` (encrypt,
    QUOTED_IDENTIFIER ON, stop on error, 30s login timeout; UTF-8 is the go-sqlcmd default).

.PARAMETER Server
    Logical server FQDN. Default: zavafinsqlserver.database.windows.net.

.PARAMETER Database
    Target database. Default: zavalending.

.PARAMETER AuthMethod
    How to authenticate. Default: ActiveDirectoryDefault (Entra via az login / managed
    identity / env). Also: ActiveDirectoryInteractive, ActiveDirectoryDeviceCode, SqlPassword.

.PARAMETER SqlUser
    SQL login name. Only used when -AuthMethod SqlPassword. Default: sqladmin.

.PARAMETER SqlPassword
    SQL password. Only used when -AuthMethod SqlPassword; prompted securely if omitted.

.EXAMPLE
    ./Deploy-Base.ps1 -Server zavafinsqlserver.database.windows.net -Database zavalending
    Entra ID via your az login; creates + seeds the base schema.

.EXAMPLE
    ./Deploy-Base.ps1 -AuthMethod SqlPassword -SqlUser sqladmin
    Classic SQL auth — prompts securely for the password.
#>
[CmdletBinding()]
param(
    [string]$Server = 'zavafinsqlserver.database.windows.net',
    [string]$Database = 'zavalending',
    [ValidateSet('ActiveDirectoryDefault','ActiveDirectoryInteractive','ActiveDirectoryDeviceCode','SqlPassword')]
    [string]$AuthMethod = 'ActiveDirectoryDefault',
    [string]$SqlUser = 'sqladmin',
    [string]$SqlPassword
)

$ErrorActionPreference = 'Stop'

# Resolve a go-sqlcmd binary. The classic ODBC sqlcmd does NOT support
# --authentication-method, so we must locate the Go build (winget: Microsoft.Sqlcmd).
function Resolve-GoSqlcmd {
    $cands = @()
    $fixed = Join-Path $env:ProgramFiles 'sqlcmd\sqlcmd.exe'
    if (Test-Path $fixed) { $cands += $fixed }
    $cands += (Get-Command sqlcmd -All -ErrorAction SilentlyContinue | ForEach-Object Source)
    foreach ($c in ($cands | Select-Object -Unique)) {
        $v = & $c '--version' 2>&1 | Out-String
        if ($LASTEXITCODE -eq 0 -and $v -match 'Version:\s*v\d') { return $c }
    }
    return $null
}

$SqlcmdExe = Resolve-GoSqlcmd
if (-not $SqlcmdExe) {
    throw "go-sqlcmd not found. Install it with: winget install sqlcmd  (the classic ODBC sqlcmd can't do Entra --authentication-method)."
}

$sqlFile = Join-Path $PSScriptRoot '01-setup-zava-lending-db.sql'
if (-not (Test-Path $sqlFile)) { throw "Missing script: $sqlFile" }

# For SQL auth only, prompt securely if no password was supplied. Entra modes need no secret.
if ($AuthMethod -eq 'SqlPassword' -and [string]::IsNullOrEmpty($SqlPassword)) {
    $secure = Read-Host -Prompt "Password for SQL login '$SqlUser'" -AsSecureString
    $SqlPassword = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))
}

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Deploy base schema + seed"                   -ForegroundColor Cyan
Write-Host " Server:   $Server"                            -ForegroundColor Cyan
Write-Host " Database: $Database"                          -ForegroundColor Cyan
Write-Host " Script:   01-setup-zava-lending-db.sql"       -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""

$sqlcmdArgs = @('-S', $Server, '-d', $Database, '-N', '-I', '-b', '-l', '30', '-i', $sqlFile)
if ($AuthMethod -eq 'SqlPassword') {
    $sqlcmdArgs += @('-U', $SqlUser, '-P', $SqlPassword)
} else {
    $sqlcmdArgs += @("--authentication-method=$AuthMethod")
}

$sw = [System.Diagnostics.Stopwatch]::StartNew()
& $SqlcmdExe @sqlcmdArgs
$sw.Stop()

if ($LASTEXITCODE -ne 0) {
    throw "sqlcmd failed (exit code $LASTEXITCODE)."
}

Write-Host ""
Write-Host ("Base schema + seed deployed in {0:N1}s." -f $sw.Elapsed.TotalSeconds) -ForegroundColor Green
Write-Host "Next — deploy the AI objects from the parent folder, in order:" -ForegroundColor White
Write-Host "  sqlcmd -S $Server -d $Database --authentication-method=ActiveDirectoryDefault -N -I -i ..\00-add-loan-narratives.sql" -ForegroundColor Gray
Write-Host "  # ...then 01-embeddings-setup.sql, 02-vector-index.sql, 03-hybrid-search-procedure.sql, 04-loan-scoring.sql" -ForegroundColor Gray
