<#
.SYNOPSIS
    Runs the Act 3 (hyperscale) demo scripts that EXECUTE LIVE on stage, in order.

.DESCRIPTION
    demo/ is a teaching-ordered view of what build/ already deployed. These scripts
    do NOT create objects — they EXEC the procedures and DML the build scripts created:

        demo/sql/00-reset.sql                -> reset demo state          (PRIMARY)
        demo/sql/03-vector-search-replica.sql-> Narrative Search          (REPLICA or primary)
        demo/sql/04-dml-insert-search.sql    -> DML on vector-indexed tbl (PRIMARY)
        demo/sql/07-execute-scoring.sql      -> AI Loan Scoring (Phi-4)   (PRIMARY)

    This covers Part 1 (the T-SQL) only. Part 2 (the Foundry agent through DAB/MCP)
    is driven separately — see demo/loan-scoring-agent/.

    The database is Azure SQL Hyperscale, so this connects with Microsoft Entra ID by
    default (-AuthMethod ActiveDirectoryDefault, which reuses your `az login`). Other Entra
    modes (Interactive/DeviceCode) and classic SQL auth (SqlPassword) are selectable via
    -AuthMethod. Step 2 runs the vector read on the optional Analytics named replica when
    -ReplicaServer is supplied; otherwise it falls back to the primary (identical result).

    Requires go-sqlcmd (winget install sqlcmd) — the classic ODBC sqlcmd can't do Entra
    --authentication-method. Uses `sqlcmd -N` (encrypt, required for Azure SQL), `-I`
    (QUOTED_IDENTIFIER ON), `-b` (stop on first error), and `-l 30` (30s login timeout,
    recommended for Entra). UTF-8 is the go-sqlcmd default (no -f needed).

.PARAMETER Server
    Primary logical server FQDN. Default: zavafinsqlserver.database.windows.net.

.PARAMETER Database
    Database name. Default: zavalending.

.PARAMETER ReplicaServer
    Optional server FQDN for step 2 (Narrative Search) if the Analytics named replica lives
    on a different logical server. Usually omitted — a named replica is a database on the
    same server, so use -ReplicaDatabase instead.

.PARAMETER ReplicaDatabase
    Optional Analytics named-replica database for step 2 (e.g. zavalending_NamedReplica).
    When omitted, step 2 runs on the primary database.

.PARAMETER AuthMethod
    How to authenticate. Default: ActiveDirectoryDefault (Entra via your az login /
    managed identity / env). Also: ActiveDirectoryInteractive (browser + MFA),
    ActiveDirectoryDeviceCode (device-code flow), or SqlPassword (classic SQL login).

.PARAMETER SqlUser
    SQL login name. Only used when -AuthMethod SqlPassword. Default: sqladmin.

.PARAMETER SqlPassword
    SQL password. Only used when -AuthMethod SqlPassword; prompted securely if omitted.

.PARAMETER Pause
    Pause and wait for Enter before each script, so you can control pacing on stage.

.EXAMPLE
    ./Run-LiveDemo.ps1
    Entra ID via your az login (ActiveDirectoryDefault); runs all five steps on the primary.

.EXAMPLE
    ./Run-LiveDemo.ps1 -ReplicaServer zavafinsql-analytics.database.windows.net -Pause
    Runs step 2 on the named replica; waits for Enter before each step (presenting).

.EXAMPLE
    ./Run-LiveDemo.ps1 -AuthMethod ActiveDirectoryInteractive
    Opens a browser sign-in (supports MFA).

.EXAMPLE
    ./Run-LiveDemo.ps1 -AuthMethod SqlPassword -SqlUser sqladmin
    Classic SQL auth — prompts securely for the password.
#>
[CmdletBinding()]
param(
    [string]$Server = 'zavafinsqlserver.database.windows.net',
    [string]$Database = 'zavalending',
    [string]$ReplicaServer,
    [string]$ReplicaDatabase,
    [ValidateSet('ActiveDirectoryDefault','ActiveDirectoryInteractive','ActiveDirectoryDeviceCode','SqlPassword')]
    [string]$AuthMethod = 'ActiveDirectoryDefault',
    [string]$SqlUser = 'sqladmin',
    [string]$SqlPassword,
    [switch]$Pause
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

# For SQL auth only, prompt securely if no password was supplied. Entra modes need no secret.
if ($AuthMethod -eq 'SqlPassword' -and [string]::IsNullOrEmpty($SqlPassword)) {
    $secure = Read-Host -Prompt "Password for SQL login '$SqlUser'" -AsSecureString
    $SqlPassword = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))
}

$scriptDir = $PSScriptRoot
$sqlDir    = Join-Path $scriptDir 'sql'

# Step 2 (Narrative Search) targets the Analytics named replica when supplied. A named
# replica is a separate DATABASE (optionally on another server); default both to primary.
$replicaServer = if ([string]::IsNullOrEmpty($ReplicaServer))   { $Server }   else { $ReplicaServer }
$replicaDb     = if ([string]::IsNullOrEmpty($ReplicaDatabase)) { $Database } else { $ReplicaDatabase }

# The demo steps, in teaching order. Server + database resolved per step.
$steps = @(
    @{ File = '00-reset.sql';                 Server = $Server;        Db = $Database;  What = 'Reset demo state on PRIMARY' }
    @{ File = '03-vector-search-replica.sql'; Server = $replicaServer; Db = $replicaDb; What = 'Narrative Search (semantic vector search)' }
    @{ File = '04-dml-insert-search.sql';     Server = $Server;        Db = $Database;  What = 'DML on vector-indexed table — instantly searchable' }
    @{ File = '07-execute-scoring.sql';       Server = $Server;        Db = $Database;  What = 'AI Loan Scoring via Phi-4 (may take several seconds)' }
)

function Invoke-DemoStep {
    param([string]$TargetServer, [string]$TargetDb, [string]$Path)

    $sqlcmdArgs = @('-S', $TargetServer, '-d', $TargetDb, '-N', '-I', '-b', '-l', '30', '-i', $Path)
    if ($AuthMethod -eq 'SqlPassword') {
        $sqlcmdArgs += @('-U', $SqlUser, '-P', $SqlPassword)
    } else {
        $sqlcmdArgs += @("--authentication-method=$AuthMethod")
    }
    & $SqlcmdExe @sqlcmdArgs
}

$total = $steps.Count
for ($i = 0; $i -lt $total; $i++) {
    $step = $steps[$i]
    $path = Join-Path $sqlDir $step.File
    if (-not (Test-Path $path)) { throw "Missing demo script: $path" }

    $onReplica = ($step.Server -ne $Server) -or ($step.Db -ne $Database)
    $target = if ($onReplica) { "$($step.Server)/$($step.Db) (replica)" } else { "$($step.Server)/$($step.Db)" }

    Write-Host ("[{0}/{1}] {2}" -f ($i + 1), $total, $step.File) -ForegroundColor Cyan
    Write-Host ("        {0}" -f $step.What) -ForegroundColor DarkGray
    Write-Host ("        -> {0}" -f $target) -ForegroundColor DarkGray

    if ($Pause) {
        Write-Host "        Press Enter to run..." -ForegroundColor Yellow -NoNewline
        [void](Read-Host)
    }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Invoke-DemoStep -TargetServer $step.Server -TargetDb $step.Db -Path $path
    $sw.Stop()

    if ($LASTEXITCODE -ne 0) {
        throw "sqlcmd failed on $($step.File) (exit code $LASTEXITCODE)."
    }
    Write-Host ("        done in {0:N1}s" -f $sw.Elapsed.TotalSeconds) -ForegroundColor Green
    Write-Host ""
}

Write-Host "Live demo scripts completed." -ForegroundColor Green
