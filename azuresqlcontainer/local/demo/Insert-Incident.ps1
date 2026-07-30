# Insert-Incident.ps1
# Inserts incident #5012 (the five-feature INSERT — JSON, REGEXP_MATCHES,
# FOR JSON PATH, AI_GENERATE_EMBEDDINGS, vector type) so the live page
# picks it up on the next Refresh.
#
# Sister script: Reset-Incident.ps1 (clears it back out).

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

$script = Join-Path $PSScriptRoot 'sqlscripts\05_create_incident.sql'

& sqlcmd -S $ServerInstance -d $Database -U $User -P $Password -C -b -i $script
