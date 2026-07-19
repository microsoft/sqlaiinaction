<#
.SYNOPSIS
    Provisions the Azure SQL Hyperscale server + database the Act 3 (hyperscale) demo
    runs on. Idempotent — safe to re-run; it only creates what's missing.

.DESCRIPTION
    The original demo assumed the logical server and `zavalending` database already
    existed in Azure (created by hand). This script makes the Act 3 demo self-contained
    by creating, if absent:

        1. the resource group
        2. the logical server (with a SQL admin login)
        2b. the current signed-in user as the server's Microsoft Entra admin, so the
            deploy/demo runners can connect with Entra (their default) — skip with -SkipEntraAdmin
        3. a server firewall rule for your client IP (and optionally Azure services)
        4. a small Hyperscale database (Gen5, 8 vCores by default — the AI demo runs on
           ~100 rows, so it does NOT need the Act 2 scale tiers)
        5. (optional) an Analytics *named replica* for demo Part 1 step 2

    After this runs, load the schema + seed and the AI objects (Entra auth by default):

        ./Deploy-Base.ps1 -Server <server>.database.windows.net -Database <db>
        # then ..\00-add-loan-narratives.sql, ..\01-embeddings-setup.sql, 02, 03, 04

    Uses the Azure CLI (`az`). Run `az login` first. Nothing here executes T-SQL — it is
    pure control-plane provisioning.

.PARAMETER ResourceGroup
    Azure resource group. Created if it does not exist. Required.

.PARAMETER Location
    Azure region for the resource group / server. Default: eastus2.

.PARAMETER Server
    Logical server *short* name (no .database.windows.net). Required. Must be globally unique.

.PARAMETER Database
    Database name. Default: zavalending.

.PARAMETER AdminUser
    SQL admin login created with the server. Default: sqladmin. Only used when the server
    is created; ignored if the server already exists.

.PARAMETER AdminPassword
    SQL admin password (SecureString). If the server must be created and this is omitted,
    you are prompted securely. Never pass this on the command line in shared history.

.PARAMETER Family
    Hardware family. Default: Gen5. (8IM / 8IH are the premium-series families used by Act 2.)

.PARAMETER VCores
    vCore capacity for the Hyperscale DB. Default: 8 (sufficient for the AI demo).

.PARAMETER BackupStorageRedundancy
    Local | Zone | Geo | GeoZone. Default: Local (cheapest; fine for a demo). Can only be
    set at create time for Hyperscale.

.PARAMETER ClientIp
    Public IP to open in the firewall. Default: auto-detected via api.ipify.org.

.PARAMETER AllowAzureServices
    Also add the 0.0.0.0 rule that allows Azure services to reach the server.

.PARAMETER SkipFirewall
    Do not add any firewall rule.

.PARAMETER CreateNamedReplica
    Also create an Analytics named replica (demo Part 1 step 2). Optional — the demo runner
    falls back to the primary when no replica exists.

.PARAMETER ReplicaName
    Named replica database name. Default: zavalending_NamedReplica.

.PARAMETER SkipEntraAdmin
    Do not set a Microsoft Entra admin on the server. By default the current signed-in user
    is set as the server's Entra admin so the deploy/demo runners can connect with Entra
    (their default). Skip only if you will manage the Entra admin yourself.

.EXAMPLE
    ./Provision-Hyperscale.ps1 -ResourceGroup zavafinrg -Server zavafinsql
    Prompts for the admin password (if the server is new), then creates a 8-vCore Hyperscale
    `zavalending` DB and opens your client IP.

.EXAMPLE
    ./Provision-Hyperscale.ps1 -ResourceGroup zavafinrg -Server zavafinsql -CreateNamedReplica -AllowAzureServices
    Same, plus an Analytics named replica and the Allow-Azure-Services firewall rule.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $ResourceGroup,
    [string] $Location = 'eastus2',
    [Parameter(Mandatory)] [string] $Server,
    [string] $Database = 'zavalending',
    [string] $AdminUser = 'sqladmin',
    [securestring] $AdminPassword,
    [ValidateSet('Gen5','8IM','8IH')] [string] $Family = 'Gen5',
    [int] $VCores = 8,
    [ValidateSet('Local','Zone','Geo','GeoZone')] [string] $BackupStorageRedundancy = 'Local',
    [string] $ClientIp,
    [switch] $AllowAzureServices,
    [switch] $SkipFirewall,
    [switch] $CreateNamedReplica,
    [string] $ReplicaName = 'zavalending_NamedReplica',
    [switch] $SkipEntraAdmin
)

$ErrorActionPreference = 'Stop'

function Assert-LastExit {
    param([string]$What)
    if ($LASTEXITCODE -ne 0) { throw "$What failed (az exit code $LASTEXITCODE)." }
}

# ── Prerequisites: az present + logged in ──
if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw "Azure CLI (az) was not found on PATH. Install it, then run 'az login'."
}
az account show -o none 2>$null
if ($LASTEXITCODE -ne 0) { throw "Not logged in to Azure. Run 'az login' first." }

$Server = $Server -replace '\.database\.windows\.net$', ''
$fqdn   = "$Server.database.windows.net"

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Provision Hyperscale — Act 3 demo"          -ForegroundColor Cyan
Write-Host " RG:       $ResourceGroup ($Location)"        -ForegroundColor Cyan
Write-Host " Server:   $fqdn"                             -ForegroundColor Cyan
Write-Host " Database: $Database ($Family, $VCores vCore, $BackupStorageRedundancy backup)" -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""

# ── 1. Resource group (idempotent) ──
Write-Host "Ensuring resource group..." -ForegroundColor Yellow
az group create -n $ResourceGroup -l $Location -o none
Assert-LastExit "Resource group create"

# ── 2. Logical server (create only if missing) ──
az sql server show -g $ResourceGroup -n $Server -o none 2>$null
if ($LASTEXITCODE -eq 0) {
    Write-Host "  Server '$Server' already exists — leaving admin login untouched." -ForegroundColor Green
} else {
    Write-Host "  Server '$Server' not found — creating." -ForegroundColor Yellow
    if (-not $AdminPassword) {
        $AdminPassword = Read-Host -Prompt "New SQL admin password for '$AdminUser'" -AsSecureString
    }
    $plainPwd = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($AdminPassword))
    try {
        az sql server create -g $ResourceGroup -n $Server -l $Location `
            -u $AdminUser -p $plainPwd -o none
        Assert-LastExit "Server create"
    } finally {
        $plainPwd = $null
    }
    Write-Host "  Server created." -ForegroundColor Green
}

# ── 2b. Entra admin (so the deploy/demo runners can use Entra auth by default) ──
if (-not $SkipEntraAdmin) {
    Write-Host "Setting Entra admin to the current signed-in user..." -ForegroundColor Yellow
    $me = az ad signed-in-user show --query "{id:id, upn:userPrincipalName, name:displayName}" -o json 2>$null | ConvertFrom-Json
    if (-not $me -or -not $me.id) {
        Write-Host "  Could not resolve the signed-in user (service principal?). Skipping Entra admin." -ForegroundColor Yellow
        Write-Host "  Set one manually or re-run with -SkipEntraAdmin to silence this." -ForegroundColor Yellow
    } else {
        $displayName = if ($me.upn) { $me.upn } else { $me.name }
        az sql server ad-admin create -g $ResourceGroup -s $Server `
            --display-name $displayName --object-id $me.id -o none
        Assert-LastExit "Entra admin create"
        Write-Host "  Entra admin set: $displayName" -ForegroundColor Green
    }
}

# ── 3. Firewall ──
if (-not $SkipFirewall) {
    if (-not $ClientIp) {
        try { $ClientIp = (Invoke-RestMethod -Uri 'https://api.ipify.org' -TimeoutSec 15).Trim() }
        catch { Write-Host "  Could not auto-detect client IP — pass -ClientIp or -SkipFirewall." -ForegroundColor Red; throw }
    }
    Write-Host "Adding firewall rule for client IP $ClientIp..." -ForegroundColor Yellow
    az sql server firewall-rule create -g $ResourceGroup -s $Server `
        -n "ClientIP" --start-ip-address $ClientIp --end-ip-address $ClientIp -o none
    Assert-LastExit "Firewall rule (client IP)"

    if ($AllowAzureServices) {
        az sql server firewall-rule create -g $ResourceGroup -s $Server `
            -n "AllowAllAzureIPs" --start-ip-address 0.0.0.0 --end-ip-address 0.0.0.0 -o none
        Assert-LastExit "Firewall rule (Azure services)"
        Write-Host "  Allow-Azure-Services rule added." -ForegroundColor Green
    }
}

# ── 4. Hyperscale database (create only if missing) ──
az sql db show -g $ResourceGroup -s $Server -n $Database -o none 2>$null
if ($LASTEXITCODE -eq 0) {
    Write-Host "  Database '$Database' already exists — leaving as-is." -ForegroundColor Green
} else {
    Write-Host "Creating Hyperscale database '$Database'..." -ForegroundColor Yellow
    az sql db create -g $ResourceGroup -s $Server -n $Database `
        -e Hyperscale --compute-model Provisioned -f $Family -c $VCores `
        --backup-storage-redundancy $BackupStorageRedundancy -o none
    Assert-LastExit "Hyperscale database create"
    Write-Host "  Database created." -ForegroundColor Green
}

# ── 5. Analytics named replica (optional) ──
if ($CreateNamedReplica) {
    az sql db show -g $ResourceGroup -s $Server -n $ReplicaName -o none 2>$null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "  Named replica '$ReplicaName' already exists — leaving as-is." -ForegroundColor Green
    } else {
        Write-Host "Creating Analytics named replica '$ReplicaName'..." -ForegroundColor Yellow
        az sql db replica create -g $ResourceGroup -s $Server -n $Database `
            --partner-server $Server --partner-database $ReplicaName `
            --secondary-type Named -f $Family -c $VCores -o none
        Assert-LastExit "Named replica create"
        Write-Host "  Named replica created: $ReplicaName" -ForegroundColor Green
    }
}

Write-Host ""
Write-Host "Provisioning complete." -ForegroundColor Green
Write-Host ""
Write-Host "Next — load schema + seed, then the AI objects (Entra auth by default):" -ForegroundColor White
Write-Host "  ./Deploy-Base.ps1 -Server $fqdn -Database $Database" -ForegroundColor Gray
Write-Host "  sqlcmd -S $fqdn -d $Database --authentication-method=ActiveDirectoryDefault -N -I -i ..\00-add-loan-narratives.sql" -ForegroundColor Gray
Write-Host "  # ...then ..\01-embeddings-setup.sql, 02-vector-index.sql, 03-hybrid-search-procedure.sql, 04-loan-scoring.sql" -ForegroundColor Gray
if ($CreateNamedReplica) {
    Write-Host ""
    Write-Host "Demo Part 1 step 2 can target the replica: $ReplicaName ($fqdn)" -ForegroundColor Gray
}
