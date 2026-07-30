# Run-HybridSearch.ps1
# Runs the Beat 3 hybrid-search query for incident #5012.

[CmdletBinding()]
param(
    [string]$ServerInstance = 'localhost,14330',
    [string]$Database       = 'zavalivesitedb',
    [string]$User           = 'sa',
    [string]$Password       = $env:SQLAI_SA_PASSWORD
)

if ([string]::IsNullOrEmpty($Password)) {
    $securePassword = Read-Host 'SA password (match container)' -AsSecureString
    $credential = [pscredential]::new($User, $securePassword)
    $Password = $credential.GetNetworkCredential().Password
}

$script = Join-Path $PSScriptRoot 'sqlscripts\06_hybrid_search.sql'

& sqlcmd -S $ServerInstance -d $Database -U $User -P $Password -C -b -i $script