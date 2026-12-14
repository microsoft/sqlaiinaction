<#
.SYNOPSIS
    Grant a colleague the MINIMUM Azure RBAC needed to run Join-NimClient.ps1 with
    ingress-IP auto-detect (az aks get-credentials + kubectl). Makes no cluster or
    SQL changes — it only creates one role assignment.

.DESCRIPTION
    This cluster (aks-nvidianim) uses LOCAL Kubernetes accounts — no Entra/AAD
    integration (aadProfile = null, verified on 2026-07-16). So the only Azure role
    required to let someone run `az aks get-credentials` and read the ingress is:

        Azure Kubernetes Service Cluster User Role
          Microsoft.ContainerService/managedClusters/listClusterUserCredential/action
          Microsoft.ContainerService/managedClusters/read

    scoped to the AKS cluster resource. NO subscription/RG Reader or Contributor is
    needed, and NO Kubernetes RBAC role is needed — the downloaded user credential is
    a client certificate, not Entra-gated.

    The colleague can also skip Azure access entirely by running
    Join-NimClient.ps1 with -IngressIP <ip>; then this grant is unnecessary.

    YOU (the person running this) must be Owner or User Access Administrator at the
    cluster scope (or higher) to create the role assignment.

.PARAMETER PrincipalId
    The colleague's Entra identity: either an object ID (GUID) or a UPN/email
    (e.g. jane@contoso.com), which is resolved to its object ID.

.PARAMETER ResourceGroup
    AKS resource group. Default: rg-nvidianim-westus2.

.PARAMETER ClusterName
    AKS cluster name. Default: aks-nvidianim.

.PARAMETER Subscription
    Azure subscription GUID. If supplied, it is selected first.

.EXAMPLE
    # Grant by UPN:
    .\Grant-NimClientAccess.ps1 -PrincipalId jane@contoso.com -Subscription 00000000-0000-0000-0000-000000000000

.EXAMPLE
    # Grant by object ID:
    .\Grant-NimClientAccess.ps1 -PrincipalId 11111111-2222-3333-4444-555555555555
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$PrincipalId,
    [string]$ResourceGroup = 'rg-nvidianim-westus2',
    [string]$ClusterName   = 'aks-nvidianim',
    [string]$Subscription
)

$ErrorActionPreference = 'Stop'
$roleName = 'Azure Kubernetes Service Cluster User Role'

Write-Host "=== Grant NIM client access — ZavaHospital ===" -ForegroundColor Cyan

if ($Subscription) {
    & az account set --subscription $Subscription
    if ($LASTEXITCODE -ne 0) { throw "az account set failed for subscription $Subscription." }
}

# Resolve the principal to an object ID (accept a GUID as-is, else treat it as a UPN)
$guidPattern = '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$'
if ($PrincipalId -match $guidPattern) {
    $objectId = $PrincipalId
    Write-Host "Principal object ID: $objectId"
} else {
    Write-Host "Resolving UPN '$PrincipalId' to an object ID ..." -ForegroundColor Yellow
    $objectId = & az ad user show --id $PrincipalId --query id -o tsv
    if ($LASTEXITCODE -ne 0 -or -not $objectId) {
        throw "Could not resolve '$PrincipalId' to an Entra object ID. Pass the object ID (GUID) directly."
    }
    Write-Host "  -> $objectId"
}

# Resolve the cluster resource ID (the assignment scope)
$clusterId = & az aks show -g $ResourceGroup -n $ClusterName --query id -o tsv
if ($LASTEXITCODE -ne 0 -or -not $clusterId) {
    throw "Could not find AKS cluster $ResourceGroup/$ClusterName."
}
Write-Host "Scope (cluster): $clusterId"

# Idempotent: skip if the assignment already exists at this scope
$existing = & az role assignment list --assignee $objectId --scope $clusterId --role $roleName --query "[].id" -o tsv
if ($existing) {
    Write-Host "Role '$roleName' already assigned to $objectId at this scope — nothing to do." -ForegroundColor Green
} else {
    Write-Host "Assigning '$roleName' ..." -ForegroundColor Yellow
    & az role assignment create --assignee-object-id $objectId --assignee-principal-type User --role $roleName --scope $clusterId -o none
    if ($LASTEXITCODE -ne 0) { throw "Role assignment failed." }
    Write-Host "  Granted." -ForegroundColor Green
}

Write-Host ""
Write-Host "=== Done — your colleague can now run (from a LOCAL-ADMIN shell on her machine): ===" -ForegroundColor Cyan
if ($Subscription) {
    Write-Host "  .\Join-NimClient.ps1 -CertificatePath .\tls.cer -Subscription $Subscription -RestartSql -Test" -ForegroundColor White
} else {
    Write-Host "  .\Join-NimClient.ps1 -CertificatePath .\tls.cer -Subscription <azure-subscription-guid> -RestartSql -Test" -ForegroundColor White
}
Write-Host ""
Write-Host "She still needs LOCAL ADMIN on her machine (UAC) + outbound TCP 443 to the ingress." -ForegroundColor DarkGray
Write-Host "Share only the public k8s\tls.cer with her over an authenticated channel; never share tls.key or tls.pfx." -ForegroundColor DarkGray
Write-Host "To skip Azure access entirely she can instead use:  .\Join-NimClient.ps1 -CertificatePath .\tls.cer -IngressIP <ip> -RestartSql -Test" -ForegroundColor DarkGray
