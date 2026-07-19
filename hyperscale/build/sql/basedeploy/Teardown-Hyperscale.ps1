<#
.SYNOPSIS
    Tears down what Provision-Hyperscale.ps1 created for the Act 3 demo. Scoped and
    confirmation-gated — deletes only what you ask for.

.DESCRIPTION
    By default this removes the Hyperscale database (and the Analytics named replica if
    present) but LEAVES the logical server and resource group in place. Widen the blast
    radius explicitly:

        (default)              -> delete the named replica, then the database
        -RemoveServer          -> also delete the logical server (removes ALL its databases)
        -RemoveResourceGroup   -> delete the entire resource group (everything in it)

    Deletion order is replica -> database -> server -> resource group (a named replica must
    be dropped before/with its primary; deleting the server or RG subsumes the DB).

    You must confirm by typing the target name, unless -Force is passed. Uses the Azure CLI
    (`az`); run `az login` first.

.PARAMETER ResourceGroup
    Azure resource group. Required.

.PARAMETER Server
    Logical server *short* name (no .database.windows.net). Required.

.PARAMETER Database
    Database to delete. Default: zavalending.

.PARAMETER ReplicaName
    Analytics named replica to delete if it exists. Default: zavalending_NamedReplica.

.PARAMETER RemoveServer
    Also delete the logical server (and therefore every database on it).

.PARAMETER RemoveResourceGroup
    Delete the entire resource group. Overrides the narrower options.

.PARAMETER Force
    Skip the interactive "type the name to confirm" prompt. Use for automation.

.EXAMPLE
    ./Teardown-Hyperscale.ps1 -ResourceGroup zavafinrg -Server zavafinsql
    Deletes the named replica (if any) and the zavalending database; leaves the server.

.EXAMPLE
    ./Teardown-Hyperscale.ps1 -ResourceGroup zavafinrg -Server zavafinsql -RemoveResourceGroup -Force
    Deletes the whole resource group without prompting.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $ResourceGroup,
    [Parameter(Mandatory)] [string] $Server,
    [string] $Database = 'zavalending',
    [string] $ReplicaName = 'zavalending_NamedReplica',
    [switch] $RemoveServer,
    [switch] $RemoveResourceGroup,
    [switch] $Force
)

$ErrorActionPreference = 'Stop'

function Assert-LastExit {
    param([string]$What)
    if ($LASTEXITCODE -ne 0) { throw "$What failed (az exit code $LASTEXITCODE)." }
}

function Confirm-Destroy {
    param([string]$Target)
    if ($Force) { return }
    Write-Host "This will PERMANENTLY delete: $Target" -ForegroundColor Red
    $typed = Read-Host "Type '$Target' to confirm"
    if ($typed -ne $Target) { throw "Confirmation did not match ('$typed' != '$Target'). Aborted." }
}

# ── Prerequisites: az present + logged in ──
if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw "Azure CLI (az) was not found on PATH. Install it, then run 'az login'."
}
az account show -o none 2>$null
if ($LASTEXITCODE -ne 0) { throw "Not logged in to Azure. Run 'az login' first." }

$Server = $Server -replace '\.database\.windows\.net$', ''

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Teardown Hyperscale — Act 3 demo"           -ForegroundColor Cyan
Write-Host " RG:     $ResourceGroup"                      -ForegroundColor Cyan
Write-Host " Server: $Server"                             -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""

# ── Widest scope first: whole resource group ──
if ($RemoveResourceGroup) {
    az group show -n $ResourceGroup -o none 2>$null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Resource group '$ResourceGroup' not found — nothing to do." -ForegroundColor Yellow
        return
    }
    Confirm-Destroy -Target $ResourceGroup
    Write-Host "Deleting resource group '$ResourceGroup'..." -ForegroundColor Yellow
    az group delete -n $ResourceGroup --yes -o none
    Assert-LastExit "Resource group delete"
    Write-Host "  Resource group deleted." -ForegroundColor Green
    return
}

# ── Named replica (delete before the primary) ──
az sql db show -g $ResourceGroup -s $Server -n $ReplicaName -o none 2>$null
if ($LASTEXITCODE -eq 0) {
    Confirm-Destroy -Target $ReplicaName
    Write-Host "Deleting named replica '$ReplicaName'..." -ForegroundColor Yellow
    az sql db delete -g $ResourceGroup -s $Server -n $ReplicaName --yes -o none
    Assert-LastExit "Named replica delete"
    Write-Host "  Named replica deleted." -ForegroundColor Green
} else {
    Write-Host "Named replica '$ReplicaName' not found — skipping." -ForegroundColor Gray
}

# ── Primary database ──
az sql db show -g $ResourceGroup -s $Server -n $Database -o none 2>$null
if ($LASTEXITCODE -eq 0) {
    Confirm-Destroy -Target $Database
    Write-Host "Deleting database '$Database'..." -ForegroundColor Yellow
    az sql db delete -g $ResourceGroup -s $Server -n $Database --yes -o none
    Assert-LastExit "Database delete"
    Write-Host "  Database deleted." -ForegroundColor Green
} else {
    Write-Host "Database '$Database' not found — skipping." -ForegroundColor Gray
}

# ── Logical server (optional) ──
if ($RemoveServer) {
    az sql server show -g $ResourceGroup -n $Server -o none 2>$null
    if ($LASTEXITCODE -eq 0) {
        Confirm-Destroy -Target $Server
        Write-Host "Deleting logical server '$Server'..." -ForegroundColor Yellow
        az sql server delete -g $ResourceGroup -n $Server --yes -o none
        Assert-LastExit "Server delete"
        Write-Host "  Server deleted." -ForegroundColor Green
    } else {
        Write-Host "Server '$Server' not found — skipping." -ForegroundColor Gray
    }
}

Write-Host ""
Write-Host "Teardown complete." -ForegroundColor Green
