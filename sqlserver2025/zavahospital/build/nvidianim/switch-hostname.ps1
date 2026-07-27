# switch-hostname.ps1
# Re-hosts the NIM AKS infrastructure + helper scripts from one hostname to another.
# Regenerates the TLS cert, updates k8s secrets/ingress, the Windows hosts file,
# the Windows Trusted Root store, and the NIM helper scripts (deploy-nim.ps1, README.md).
#
# Does NOT run any SQL and does NOT modify build/sql/*. The build scripts own the
# endpoint URL (build/sql/05_ai_model.sql, 10_clinical_recommendation.sql).
# nim-aks.local is a fixed local alias — only the ingress IP changes per deploy
# (handled by the hosts-file mapping), so this script is normally a one-time
# migration off the original Azure FQDN.
#
# Usage: .\switch-hostname.ps1 -NewHostname nim-aks.local
#        .\switch-hostname.ps1 -NewHostname nim-aks.local -IngressIP <aks-ingress-ip>
param(
    [Parameter(Mandatory)]
    [string]$NewHostname,

    [string]$IngressIP,

    [string]$OldHostname = 'aks-nvidianim.westus2.cloudapp.azure.com',

    # Self-signed cert PFX password. Override via the NIM_PFX_PASSWORD env var;
    # the fallback is only for this throwaway local (CN=nim-aks.local) demo cert.
    [string]$PfxPassword = $(if ($env:NIM_PFX_PASSWORD) { $env:NIM_PFX_PASSWORD } else { 'NimCert123!' })
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$k8sDir = Join-Path $scriptDir 'k8s'

# Ensure kubectl is on PATH
$env:PATH += ";$HOME\.azure-kubectl;$HOME\.azure-kubelogin"

# Auto-detect ingress IP from cluster if not provided
if (-not $IngressIP) {
    $IngressIP = kubectl get ingress nim-ingress -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>$null
    if (-not $IngressIP) {
        Write-Error "Could not detect ingress IP. Provide -IngressIP parameter."
        return
    }
    Write-Host "Auto-detected ingress IP: $IngressIP" -ForegroundColor Yellow
}

Write-Host "=== Switching hostname: $OldHostname -> $NewHostname ===" -ForegroundColor Cyan
Write-Host "Ingress IP: $IngressIP" -ForegroundColor Yellow
Write-Host ""

# ============================================================
# 1. Generate new TLS certificate
# ============================================================
Write-Host "[1/6] Generating TLS certificate for $NewHostname ..." -ForegroundColor Yellow

# Find openssl (Git ships one)
$openssl = Get-Command openssl -ErrorAction SilentlyContinue
if (-not $openssl) {
    $openssl = Get-ChildItem "C:\Program Files\Git" -Recurse -Filter "openssl.exe" -ErrorAction SilentlyContinue |
               Where-Object { $_.FullName -like '*\usr\bin\*' } | Select-Object -First 1
    if ($openssl) { $openssl = $openssl.FullName } else {
        Write-Error "openssl not found. Install Git for Windows or add openssl to PATH."
        return
    }
} else {
    $openssl = $openssl.Source
}

# Find openssl config
$opensslConf = Get-ChildItem "C:\Program Files\Git" -Recurse -Filter "openssl.cnf" -ErrorAction SilentlyContinue | Select-Object -First 1
if ($opensslConf) {
    $env:OPENSSL_CONF = $opensslConf.FullName
    Write-Host "  Using OpenSSL config: $($opensslConf.FullName)" -ForegroundColor DarkGray
}

$tlsKey  = Join-Path $k8sDir 'tls.key'
$tlsCrt  = Join-Path $k8sDir 'tls.crt'
$tlsPfx  = Join-Path $k8sDir 'tls.pfx'

& $openssl req -x509 -nodes -days 365 -newkey rsa:2048 `
    -keyout $tlsKey -out $tlsCrt `
    -subj "/CN=$NewHostname" `
    -addext "subjectAltName=DNS:$NewHostname"

if ($LASTEXITCODE -ne 0) { Write-Error "Failed to generate certificate"; return }

# Export PFX for SQL Server
& $openssl pkcs12 -export -out $tlsPfx -inkey $tlsKey -in $tlsCrt -passout "pass:$PfxPassword"
if ($LASTEXITCODE -ne 0) { Write-Error "Failed to export PFX"; return }

# Get thumbprint for verification
$cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($tlsCrt)
$thumbprint = $cert.Thumbprint
Write-Host "  Certificate generated: CN=$NewHostname, Thumbprint=$thumbprint" -ForegroundColor Green

# DER copy (tls.cer) for manual Trusted Root import via certlm.msc if ever needed
$tlsCer = Join-Path $k8sDir 'tls.cer'
& $openssl x509 -in $tlsCrt -outform DER -out $tlsCer
if ($LASTEXITCODE -ne 0) { Write-Warning "DER (tls.cer) conversion failed" }

# ============================================================
# 2. Update k8s TLS secrets
# ============================================================
Write-Host "[2/6] Updating k8s TLS secrets ..." -ForegroundColor Yellow

kubectl create secret tls nim-tls `
    --cert=$tlsCrt --key=$tlsKey `
    --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret tls nim-tls `
    --cert=$tlsCrt --key=$tlsKey `
    -n app-routing-system `
    --dry-run=client -o yaml | kubectl apply -n app-routing-system -f -

Write-Host "  TLS secrets updated in default + app-routing-system" -ForegroundColor Green

# ============================================================
# 3. Update ingress.yaml and apply
# ============================================================
Write-Host "[3/6] Updating ingress for $NewHostname ..." -ForegroundColor Yellow

$ingressFile = Join-Path $k8sDir 'ingress.yaml'
$ingressContent = Get-Content $ingressFile -Raw
$ingressContent = $ingressContent -replace [regex]::Escape($OldHostname), $NewHostname
Set-Content $ingressFile -Value $ingressContent -NoNewline

kubectl apply -f $ingressFile
Write-Host "  Ingress applied with host=$NewHostname" -ForegroundColor Green

# ============================================================
# 4. Add hosts file entry
# ============================================================
Write-Host "[4/6] Updating hosts file ..." -ForegroundColor Yellow

$entry = "$IngressIP  $NewHostname"

# Hosts file requires admin — use elevated PowerShell
$hostsCmd = @"
if (-not (Select-String -Path 'C:\Windows\System32\drivers\etc\hosts' -Pattern '$([regex]::Escape($NewHostname))' -Quiet)) {
    Add-Content -Path 'C:\Windows\System32\drivers\etc\hosts' -Value '$entry'
}
"@
Start-Process powershell -Verb RunAs -ArgumentList "-Command", $hostsCmd -Wait
Write-Host "  Added: $entry" -ForegroundColor Green

# ============================================================
# 5. Import cert to Windows Trusted Root
# ============================================================
Write-Host "[5/6] Importing certificate to Windows Trusted Root ..." -ForegroundColor Yellow

# Trusted Root store requires admin — use elevated PowerShell
Start-Process powershell -Verb RunAs -ArgumentList "-Command", "Import-Certificate -FilePath '$tlsCrt' -CertStoreLocation 'Cert:\LocalMachine\Root'" -Wait
Write-Host "  Certificate added to Trusted Root" -ForegroundColor Green

# ============================================================
# 6. Update NIM helper + doc scripts to the new hostname
# ============================================================
Write-Host "[6/6] Updating NIM helper scripts ..." -ForegroundColor Yellow

$filesToUpdate = @(
    (Join-Path $scriptDir 'deploy-nim.ps1'),
    (Join-Path $scriptDir 'README.md')
)

foreach ($f in $filesToUpdate) {
    if (Test-Path $f) {
        $content = Get-Content $f -Raw
        if ($content -match [regex]::Escape($OldHostname)) {
            $content = $content -replace [regex]::Escape($OldHostname), $NewHostname
            Set-Content $f -Value $content -NoNewline
            Write-Host "  Updated: $(Split-Path $f -Leaf)" -ForegroundColor DarkGray
        }
    }
}

# ============================================================
# Done
# ============================================================
Write-Host ""
Write-Host "=== Hostname switch complete ===" -ForegroundColor Green
Write-Host "Old: $OldHostname"
Write-Host "New: $NewHostname -> $IngressIP"
Write-Host "Cert thumbprint: $thumbprint"
Write-Host ""
Write-Host "Test with:" -ForegroundColor Cyan
Write-Host "  .\test-embedding.ps1"
Write-Host "  .\test-chat.ps1"
