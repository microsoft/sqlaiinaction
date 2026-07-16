<#
.SYNOPSIS
    One-shot Foundry Local setup for ZavaClinIQ.

.DESCRIPTION
    Performs every Foundry Local operation the demo needs against the
    0.10.x (public preview) CLI:

      1. Verifies the Foundry Local CLI is installed and >= the required
         version. If missing/too old, installs it with winget
         (Microsoft.FoundryLocal).
      2. Pins the daemon to a fixed TCP port so the Caddy reverse proxy
         has a stable upstream target (only if not already pinned).
      3. Ensures the local Foundry daemon is running on that port
         (starts it only if it isn't already up on that port).
      4. Downloads the embedding + chat models (skips ones already cached).
      5. Loads both models into the daemon (idempotent: fast no-op if already loaded).
      6. Verifies /v1/models and runs an embeddings smoke test.
      7. Installs (if needed) and starts the Caddy HTTPS reverse proxy
         in front of the daemon using build\Caddyfile.
      8. Trusts Caddy's root CA in the Local Computer store and restarts
         SQL Server (self-elevates with one UAC prompt; skipped when the
         CA is already trusted, so repeat runs never prompt).

    In 0.10.x a single daemon serves ALL loaded models on ONE port
    (unlike the older two-port topology). Caddy fronts it with HTTPS:
        https://localhost:8444  ->  http://127.0.0.1:<Port>   (embeddings)
        https://localhost:8445  ->  http://127.0.0.1:<Port>   (chat)

    Foundry Local installation itself is documented in ../readme.md.

.PARAMETER Port
    Fixed TCP port for the Foundry daemon. Default 5273. Caddy must
    reverse_proxy 8444 and 8445 to this port.

.PARAMETER EmbeddingModel
    Embedding model alias. Default 'qwen3-embedding-0.6b' (1024 dims).

.PARAMETER ChatModel
    Chat model alias. Default 'phi-4' (auto-selects the best GPU variant).

.PARAMETER MinVersion
    Minimum acceptable Foundry Local CLI version. Default '0.10.1'.

.PARAMETER CaddyfilePath
    Path to the Caddyfile. Default: build\Caddyfile next to this script.

.PARAMETER SkipCaddy
    Do not install or start Caddy.

.PARAMETER SkipInstall
    Do not attempt a winget install (Foundry Local or Caddy) even if missing/too old.

.PARAMETER SqlServiceName
    Windows service name of the SQL Server engine to restart after importing the
    Caddy root CA. Default 'MSSQLSERVER' (default instance); auto-detected if not found.

.PARAMETER SkipCertTrust
    Do not import Caddy's root CA / restart SQL Server (no elevation, no UAC prompt).
    Use when you'll trust the cert by other means.

.EXAMPLE
    .\Setup-FoundryLocal.ps1

.EXAMPLE
    .\Setup-FoundryLocal.ps1 -Port 5273 -SkipInstall
#>
[CmdletBinding()]
param(
    [int]    $Port           = 5273,
    [string] $EmbeddingModel = 'qwen3-embedding-0.6b',
    [string] $ChatModel      = 'phi-4',
    [string] $MinVersion     = '0.10.1',
    [string] $CaddyfilePath  = (Join-Path $PSScriptRoot 'Caddyfile'),
    [string] $SqlServiceName = 'MSSQLSERVER',
    [switch] $SkipCaddy,
    [switch] $SkipInstall,
    [switch] $SkipCertTrust
)

$ErrorActionPreference = 'Stop'

# The Foundry CLI prints UTF-8 status glyphs (● / ■ / ▲). Decode native command
# output as UTF-8 so they render correctly instead of mojibake (ΓùÅ, Γûá, ...).
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new()

function Write-Step { param([string]$Message) Write-Host "`n=== $Message ===" -ForegroundColor Cyan }

function Get-FoundryVersion {
    if (-not (Get-Command foundry -ErrorAction SilentlyContinue)) { return $null }
    $raw = (& foundry --version 2>&1 | Select-Object -First 1)
    $m = [regex]::Match([string]$raw, '\d+\.\d+\.\d+')
    if ($m.Success) { return [version]$m.Value }
    return $null
}

function Resolve-PathFromEnv {
    # winget updates the persisted PATH, not the live session; re-read it.
    $env:PATH = [Environment]::GetEnvironmentVariable('PATH','Machine') + ';' +
                [Environment]::GetEnvironmentVariable('PATH','User')
}

function Resolve-CaddyExe {
    param([switch]$Install)
    $cmd = Get-Command caddy -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    Resolve-PathFromEnv
    $cmd = Get-Command caddy -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    if ($Install) {
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
            throw "winget is not available. Install Caddy manually (winget install CaddyServer.Caddy) and re-run."
        }
        Write-Host "Installing Caddy via winget (CaddyServer.Caddy)..." -ForegroundColor Yellow
        # Pipe winget output to the host so it does NOT leak into this
        # function's return value (which must be only the caddy.exe path).
        winget install --id CaddyServer.Caddy --exact --source winget `
            --accept-package-agreements --accept-source-agreements | Out-Host
        Resolve-PathFromEnv
        $cmd = Get-Command caddy -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
        $link = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\caddy.exe'
        if (Test-Path $link) { return $link }
        throw "Caddy installed but not found on PATH. Open a new terminal and re-run, or run build\Caddyfile manually."
    }
    return $null
}

function Get-DaemonStatus {
    # Returns the parsed 'foundry server status' object, or $null if the
    # daemon is not running / the status could not be parsed.
    try { return (foundry server status --output json 2>$null | ConvertFrom-Json) }
    catch { return $null }
}

# --------------------------------------------------------------------------
# 1. Ensure the CLI is installed and new enough
# --------------------------------------------------------------------------
Write-Step "Verifying Foundry Local CLI (>= $MinVersion)"
$min = [version]$MinVersion
$ver = Get-FoundryVersion

if ($null -eq $ver -or $ver -lt $min) {
    if ($ver) { Write-Host "Found Foundry Local $ver (too old)." -ForegroundColor Yellow }
    else      { Write-Host "Foundry Local CLI not found." -ForegroundColor Yellow }

    if ($SkipInstall) {
        throw "Foundry Local >= $MinVersion is required. Install it (winget install Microsoft.FoundryLocal) and re-run, or drop -SkipInstall."
    }

    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        throw "winget is not available. Install Foundry Local manually (winget install Microsoft.FoundryLocal) and re-run."
    }

    Write-Host "Installing Foundry Local via winget (Microsoft.FoundryLocal)..." -ForegroundColor Yellow
    winget install --id Microsoft.FoundryLocal --exact --source winget `
        --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) {
        # -1978335189 = "No applicable upgrade / already installed"
        throw "winget install failed with exit code $LASTEXITCODE."
    }

    $ver = Get-FoundryVersion
    if ($null -eq $ver -or $ver -lt $min) {
        throw "Foundry Local is still < $MinVersion after install (found: $ver). If an older AppX package is shadowing the CLI, remove it: Get-AppxPackage *foundry* | Remove-AppxPackage. Then open a new terminal and re-run."
    }
}
Write-Host "Foundry Local $ver OK." -ForegroundColor Green

# --------------------------------------------------------------------------
# 2. Pin the daemon port (stable upstream for Caddy)
# --------------------------------------------------------------------------
Write-Step "Pinning daemon port to $Port"
# Only change the port if it isn't already pinned: 'config set port --force'
# restarts the daemon (which unloads models), so skip it when already correct.
$cfg = (foundry config show 2>&1 | Out-String)
$portMatch = [regex]::Match($cfg, 'port[^\d\r\n]+(\d+)')
if ($portMatch.Success -and [int]$portMatch.Groups[1].Value -eq $Port) {
    Write-Host "Port already pinned to $Port." -ForegroundColor Green
} else {
    # --force applies the daemon-affecting change without the interactive
    # "restart the daemon now?" confirmation prompt.
    foundry config set port $Port --force | Out-Host
}

# --------------------------------------------------------------------------
# 3. (Re)start the daemon on the pinned port
# --------------------------------------------------------------------------
Write-Step "Ensuring Foundry daemon is running on port $Port"
$status = Get-DaemonStatus
if ($status -and $status.running -and ($status.webUrls -match ":$Port")) {
    Write-Host "Daemon already running on port $Port." -ForegroundColor Green
} else {
    if ($status -and $status.running) {
        Write-Host "Daemon running on a different port; restarting on $Port." -ForegroundColor Yellow
        foundry server stop 2>&1 | Out-Null
    }
    foundry server start --port $Port | Out-Host
    $status = Get-DaemonStatus
    if (-not $status -or -not $status.running -or -not ($status.webUrls -match ":$Port")) {
        throw "Daemon did not come up on port $Port. Status: $($status | ConvertTo-Json -Compress)"
    }
}
$baseUrl = ($status.webUrls | Where-Object { $_ -match ":$Port" } | Select-Object -First 1)
Write-Host "Daemon ready at $baseUrl" -ForegroundColor Green

# --------------------------------------------------------------------------
# 4. Download models (skip anything already in the local cache)
# --------------------------------------------------------------------------
$cacheList = (foundry cache list 2>&1 | Out-String)
foreach ($model in @($EmbeddingModel, $ChatModel)) {
    if ($cacheList -match [regex]::Escape($model)) {
        Write-Step "Model already cached: $model"
        Write-Host "  Skipping download." -ForegroundColor DarkGray
    } else {
        Write-Step "Downloading model: $model"
        foundry model download $model | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "Download failed for '$model' (exit $LASTEXITCODE)." }
    }
}

# --------------------------------------------------------------------------
# 5. Load models into the daemon.
#    'foundry model load' is idempotent WITHOUT --force: ~0.4s no-op when the
#    model is already loaded, ~50s when it actually loads. Do NOT guard this
#    with /v1/models -- that endpoint lists CACHED models, not in-memory loaded
#    ones, so it false-skips on a freshly started daemon.
# --------------------------------------------------------------------------
foreach ($model in @($EmbeddingModel, $ChatModel)) {
    Write-Step "Loading model: $model"
    foundry model load $model | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Load failed for '$model' (exit $LASTEXITCODE)." }
}

# --------------------------------------------------------------------------
# 6. Verify the OpenAI-compatible endpoint
# --------------------------------------------------------------------------
Write-Step "Verifying $baseUrl/v1/models"
$models = Invoke-RestMethod -Uri "$baseUrl/v1/models" -Method Get
$modelIds = @($models.data.id)
Write-Host "Loaded model ids:" -ForegroundColor Green
$modelIds | ForEach-Object { Write-Host "  - $_" }

# Resolve the concrete variant ids the daemon exposes (mirrors what the SQL
# care-plan proc discovers at runtime). Fall back to the friendly aliases.
$embId  = @($modelIds | Where-Object { $_ -match 'embed|qwen3' })[0]; if (-not $embId)  { $embId  = $EmbeddingModel }
$chatId = @($modelIds | Where-Object { $_ -match 'phi' })[0];         if (-not $chatId) { $chatId = $ChatModel }

Write-Step "Embeddings smoke test"
try {
    $body = @{ model = $EmbeddingModel; input = 'clinical evidence smoke test' } | ConvertTo-Json
    $emb  = Invoke-RestMethod -Uri "$baseUrl/v1/embeddings" -Method Post `
                -ContentType 'application/json' -Body $body
    $dims = @($emb.data[0].embedding).Count
    if ($dims -eq 1024) {
        Write-Host "Embeddings OK — returned $dims dimensions." -ForegroundColor Green
    } else {
        Write-Host "Embeddings returned $dims dimensions (expected 1024)." -ForegroundColor Yellow
    }
} catch {
    Write-Host "Embeddings smoke test could not complete: $($_.Exception.Message)" -ForegroundColor Yellow
    Write-Host "The model may still be warming up; retry the SQL embeddings step in a moment." -ForegroundColor Yellow
}

# --------------------------------------------------------------------------
# 7. Ensure Caddy HTTPS reverse proxy is installed and running
# --------------------------------------------------------------------------
if (-not $SkipCaddy) {
    Write-Step "Starting Caddy reverse proxy"
    if (-not (Test-Path $CaddyfilePath)) { throw "Caddyfile not found: $CaddyfilePath" }
    $caddy = Resolve-CaddyExe -Install:(-not $SkipInstall)
    if (-not $caddy) {
        Write-Host "Caddy not found and install skipped. Install it (winget install CaddyServer.Caddy) and run: caddy start --config `"$CaddyfilePath`" --adapter caddyfile" -ForegroundColor Yellow
    } else {
        & $caddy stop 2>&1 | Out-Null   # try the admin API first (no-op if admin off)
        # The Caddyfile sets 'admin off', so 'caddy stop' can't stop an existing
        # instance via the admin API. Kill any running caddy process directly so
        # the fresh 'caddy start' can bind 8444/8445.
        $existingCaddy = Get-Process caddy -ErrorAction SilentlyContinue
        if ($existingCaddy) {
            $existingCaddy | Stop-Process -Force -ErrorAction SilentlyContinue
            # Wait (bounded) for the old process to release 8444/8445 before the
            # fresh 'caddy start', so it doesn't fail to bind.
            foreach ($i in 1..20) {
                if (-not (Get-Process caddy -ErrorAction SilentlyContinue)) { break }
                Start-Sleep -Milliseconds 300
            }
        }
        # caddy start launches a DETACHED background daemon that keeps its
        # stdout/stderr handles open for its whole lifetime. Do NOT use -Wait
        # or redirect to a PowerShell-held handle: -Wait blocks until those
        # streams hit EOF, which never happens while the daemon lives. Launch
        # it fire-and-forget, then poll the port to confirm readiness.
        # NOTE: On first run Windows Defender Firewall prompts to allow Caddy
        # (it opens an HTTP/3 UDP listener). See ../readme.md.
        $caddyLog = Join-Path $env:TEMP 'zava-caddy.log'
        Start-Process -FilePath $caddy `
            -ArgumentList @('start','--config', $CaddyfilePath, '--adapter','caddyfile') `
            -NoNewWindow `
            -RedirectStandardOutput $caddyLog -RedirectStandardError "$caddyLog.err" | Out-Null
        # Wait (bounded) for Caddy to bind the embeddings port.
        $ready = $false
        foreach ($i in 1..20) {
            $tcp = New-Object System.Net.Sockets.TcpClient
            try {
                if ($tcp.ConnectAsync('127.0.0.1', 8444).Wait(500)) { $ready = $true; break }
            } catch { } finally { $tcp.Dispose() }
            Start-Sleep -Milliseconds 250
        }
        if ($ready) {
            Write-Host "Caddy running: https://localhost:8444 (embeddings), https://localhost:8445 (chat)" -ForegroundColor Green
            Write-Host "  (Caddy log: $caddyLog)" -ForegroundColor DarkGray
        } else {
            Get-Content $caddyLog, "$caddyLog.err" -ErrorAction SilentlyContinue | Write-Host
            throw "Caddy did not start listening on :8444 within the timeout. See $caddyLog"
        }
    }
}

# --------------------------------------------------------------------------
# 7.5 Trust Caddy's root CA in the Local Computer store so SQL Server (and the
#     HTTPS sanity check below) can validate the TLS chain. This is the only
#     step that needs admin, so it self-elevates a small child process (one UAC
#     prompt) that imports the cert and restarts SQL. Skipped when the CA is
#     already trusted, so repeat runs never prompt for UAC.
# --------------------------------------------------------------------------
$certJustImported = $false
if (-not $SkipCaddy -and -not $SkipCertTrust) {
    Write-Step "Trusting Caddy root CA (Local Computer store)"
    $rootCrt = Join-Path $env:APPDATA 'Caddy\pki\authorities\local\root.crt'
    if (-not (Test-Path $rootCrt)) {
        Write-Host "  Root CA not found at $rootCrt; skipping (start Caddy once to generate it)." -ForegroundColor Yellow
    } else {
        $caCert  = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 $rootCrt
        $already = Get-ChildItem Cert:\LocalMachine\Root -ErrorAction SilentlyContinue |
                   Where-Object Thumbprint -eq $caCert.Thumbprint
        if ($already) {
            Write-Host "  Root CA already trusted (thumbprint $($caCert.Thumbprint)); no import, no SQL restart." -ForegroundColor Green
        } else {
            # Resolve the SQL Server engine service to restart after the import.
            $svcName = $SqlServiceName
            if (-not (Get-Service -Name $svcName -ErrorAction SilentlyContinue)) {
                $detected = Get-Service -ErrorAction SilentlyContinue |
                            Where-Object { $_.Name -eq 'MSSQLSERVER' -or $_.Name -like 'MSSQL$*' } |
                            Select-Object -First 1
                if ($detected) { $svcName = $detected.Name }
            }
            Write-Host "  Importing root CA and restarting SQL service '$svcName' (a UAC prompt will appear)..." -ForegroundColor Yellow
            # Import + service restart both require admin: run one elevated child that does both.
            $elev = @"
`$ErrorActionPreference = 'Stop'
try { Import-Certificate -FilePath '$rootCrt' -CertStoreLocation 'Cert:\LocalMachine\Root' | Out-Null }
catch { Write-Host ('Cert import failed: ' + `$_.Exception.Message); exit 3 }
if (Get-Service -Name '$svcName' -ErrorAction SilentlyContinue) {
    try { Restart-Service -Name '$svcName' -Force -ErrorAction Stop }
    catch { Write-Host ('SQL restart failed: ' + `$_.Exception.Message); exit 4 }
}
exit 0
"@
            $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($elev))
            $exit = -1
            try {
                $proc = Start-Process -FilePath 'powershell.exe' -Verb RunAs -Wait -PassThru `
                            -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',$encoded)
                $exit = $proc.ExitCode
            } catch {
                Write-Host "  UAC was declined or the elevated step failed: $($_.Exception.Message)" -ForegroundColor Red
            }
            $now = Get-ChildItem Cert:\LocalMachine\Root -ErrorAction SilentlyContinue |
                   Where-Object Thumbprint -eq $caCert.Thumbprint
            if ($now) {
                $certJustImported = $true
                Write-Host "  Root CA trusted and SQL '$svcName' restarted." -ForegroundColor Green
            } else {
                Write-Host "  Root CA still not trusted (elevated step exit $exit). Import it manually (see ../readme.md)." -ForegroundColor Red
            }
        }
    }
}

# --------------------------------------------------------------------------
# 8. HTTPS sanity check THROUGH Caddy — validates the exact path SQL uses
#    (SQL 2025 -> Caddy TLS -> daemon) and that BOTH models actually respond.
#    Also doubles as a cert-trust check: a TLS error here means the root CA
#    has not been imported yet (see ../readme.md).
# --------------------------------------------------------------------------
if (-not $SkipCaddy) {
    Write-Step "HTTPS sanity check via Caddy (8444 embeddings, 8445 chat)"

    # 8444 -> embeddings
    try {
        $body = @{ model = $embId; input = 'clinical evidence https check' } | ConvertTo-Json
        $r    = Invoke-RestMethod -Uri 'https://localhost:8444/v1/embeddings' -Method Post `
                    -ContentType 'application/json' -Body $body
        $d = @($r.data[0].embedding).Count
        if ($d -eq 1024) { Write-Host "  8444 embeddings OK — $d dimensions." -ForegroundColor Green }
        else             { Write-Host "  8444 embeddings returned $d dimensions (expected 1024)." -ForegroundColor Yellow }
    } catch {
        Write-Host "  8444 embeddings FAILED: $($_.Exception.Message)" -ForegroundColor Red
        if ($certJustImported) {
            Write-Host "  The root CA was just imported this run; this PowerShell session may not" -ForegroundColor Yellow
            Write-Host "  see it until reopened. SQL Server was restarted and is unaffected." -ForegroundColor Yellow
        } else {
            Write-Host "  If this is a TLS/trust error, import Caddy's root CA (see ../readme.md)." -ForegroundColor Yellow
        }
    }

    # 8445 -> chat completion
    try {
        $body = @{ model = $chatId; max_tokens = 5;
                   messages = @(@{ role = 'user'; content = 'Reply with the single word: ok' }) } | ConvertTo-Json -Depth 5
        $r   = Invoke-RestMethod -Uri 'https://localhost:8445/v1/chat/completions' -Method Post `
                   -ContentType 'application/json' -Body $body
        $txt = $r.choices[0].message.content
        if ($txt) { Write-Host "  8445 chat OK — reply: $($txt.Trim())" -ForegroundColor Green }
        else      { Write-Host "  8445 chat returned an empty completion." -ForegroundColor Yellow }
    } catch {
        Write-Host "  8445 chat FAILED: $($_.Exception.Message)" -ForegroundColor Red
        if ($certJustImported) {
            Write-Host "  The root CA was just imported this run; this PowerShell session may not" -ForegroundColor Yellow
            Write-Host "  see it until reopened. SQL Server was restarted and is unaffected." -ForegroundColor Yellow
        } else {
            Write-Host "  If this is a TLS/trust error, import Caddy's root CA (see ../readme.md)." -ForegroundColor Yellow
        }
    }
}

# --------------------------------------------------------------------------
# Summary
# --------------------------------------------------------------------------
Write-Step "Done"
Write-Host "Foundry daemon:  $baseUrl" -ForegroundColor Green
Write-Host "Caddy proxy:     https://localhost:8444 (embeddings), https://localhost:8445 (chat) -> 127.0.0.1:$Port" -ForegroundColor Green
Write-Host ""
if ($SkipCaddy -or $SkipCertTrust) {
    Write-Host "Cert trust was skipped. If SQL can't validate Caddy's TLS cert, import" -ForegroundColor Cyan
    Write-Host "%APPDATA%\Caddy\pki\authorities\local\root.crt into the Local Computer 'Trusted" -ForegroundColor Cyan
    Write-Host "Root Certification Authorities' store (certlm.msc) and restart SQL. See ../readme.md." -ForegroundColor Cyan
} else {
    Write-Host "Caddy root CA is trusted in the Local Computer store (imported + SQL restarted automatically if needed)." -ForegroundColor Cyan
    Write-Host "See ../readme.md for details." -ForegroundColor Cyan
}

# Native commands above (e.g. 'caddy stop' when Caddy wasn't running) may have
# left $LASTEXITCODE non-zero even though setup succeeded. Exit 0 explicitly;
# failures use 'throw', which already surfaces a non-zero exit code.
exit 0
