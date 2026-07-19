<#
.SYNOPSIS
    Tests connectivity to the SQL container and prints @@VERSION + edition details.

.DESCRIPTION
    Waits for SQL to accept connections on localhost,<Port> and runs SELECT @@VERSION.
    Independent of how the container was started.

.PARAMETER Port
    Host port to connect to. Default: 14330.

.PARAMETER SaPassword
    SA password.
    Default: value of $env:SQLAI_SA_PASSWORD. Required.

.PARAMETER TimeoutSeconds
    How long to wait for SQL to become ready. Default: 120.

.PARAMETER ContainerName
    Optional. If sqlcmd never connects, the script will tail this container's logs.
    Default: azsql-zavalivesite.

.EXAMPLE
    .\Test-AzureSqlConnection.ps1
#>
[CmdletBinding()]
param(
    [int]$Port = 14330,
    [string]$SaPassword = $env:SQLAI_SA_PASSWORD,
    [int]$TimeoutSeconds = 120,
    [string]$ContainerName = 'azsql-zavalivesite'
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrEmpty($SaPassword)) {
    throw 'SaPassword required. Pass -SaPassword or set $env:SQLAI_SA_PASSWORD.'
}

$sqlcmd = (Get-Command sqlcmd -ErrorAction Stop).Source
Write-Host "sqlcmd : $sqlcmd"

$server = "localhost,$Port"
Write-Host "`n=== Waiting for SQL on $server (timeout ${TimeoutSeconds}s) ===" -ForegroundColor Cyan
$ready    = $false
$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
$lastErr  = $null
while ((Get-Date) -lt $deadline) {
    $out = & $sqlcmd -S $server -d master -U sa -P $SaPassword -C -h -1 -l 5 -Q 'SELECT 1' 2>&1
    if ($LASTEXITCODE -eq 0) { $ready = $true; break }
    $lastErr = $out
    Start-Sleep -Seconds 2
}
if (-not $ready) {
    if (Get-Command docker -ErrorAction SilentlyContinue) {
        $exists = docker ps -a --filter "name=^/$ContainerName$" --format '{{.ID}}'
        if ($exists) {
            Write-Host "Container '$ContainerName' logs (tail):" -ForegroundColor Yellow
            docker logs --tail 80 $ContainerName | Out-Host
        }
    }
    throw "SQL did not become ready within ${TimeoutSeconds}s. Last sqlcmd error:`n$lastErr"
}
Write-Host "SQL is online." -ForegroundColor Green

# -h -1 (no header) + -W (trim trailing whitespace) keep this to clean, single
# lines instead of the wide, space-padded columns sqlcmd emits by default.
Write-Host "`n=== SQL Server ===" -ForegroundColor Cyan
& $sqlcmd -S $server -U sa -P $SaPassword -C -b -I -h -1 -W -Q @"
SET NOCOUNT ON;
SELECT CONVERT(varchar(30), SERVERPROPERTY('ProductVersion')) + '  |  ' +
       CONVERT(varchar(40), SERVERPROPERTY('Edition'))        + '  |  ' +
       'EngineEdition=' + CONVERT(varchar(4),  SERVERPROPERTY('EngineEdition')) + '  |  ' +
       'Level='         + CONVERT(varchar(20), SERVERPROPERTY('ProductLevel'));
SELECT CONVERT(varchar(512), @@VERSION);
"@
if ($LASTEXITCODE -ne 0) { throw "Version query failed." }
