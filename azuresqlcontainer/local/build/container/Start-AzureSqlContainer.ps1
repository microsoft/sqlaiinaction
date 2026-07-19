<#
.SYNOPSIS
    Pulls and runs a SQL Server / Azure SQL container. No SQL connectivity test.

.DESCRIPTION
    Idempotent by default — it never disturbs a healthy container:
      * Container already running   -> does nothing.
      * Container exists but stopped -> `docker start` (no recreate, no data loss).
      * Container missing           -> creates it (auth + pull as needed, run).

    Recreate / image refresh are explicit, because both are destructive:
      * -Recreate (alias -Force) removes the container and runs a fresh one from
        the local image (use to move ports or reset state; keeps the image).
      * -Pull removes the container AND the local image, then re-pulls fresh and
        runs — a deterministic re-download, not a "tag up to date" skip. This is
        how you pick up an updated preview image; a running container never
        auto-updates.

    On the create/recreate path it:
      1. Verifies docker is installed and resolves the image.
      2. Removes the existing container (recreate path) via
         Remove-AzureSqlContainer.ps1 — and, with -Pull, the local image too.
      3. Reuses the local image, or (missing / -Pull) authenticates and pulls:
         the Azure SQL preview registry uses a token `docker login` from a local
         creds file (-RegistryCredsFile); other *.azurecr.io registries use
         `az acr login` (AAD); public registries (e.g. mcr.microsoft.com) need
         no auth.
      4. Runs the container detached on -Port (default 14330).

    Use Test-AzureSqlConnection.ps1 separately to validate SQL is up.

.PARAMETER Image
    Full image reference. Resolution order:
      1. -Image parameter value if non-empty
      2. $env:SQLAI_SQL_IMAGE if set
      3. Default: the Azure SQL Database preview container
         'sqldbpreview-dpgaeqhmgphzd4bk.azurecr.io/azure-sql/db-dev:latest'

    The preview registry needs a token `docker login` (see -RegistryCredsFile);
    the sign-in + pull steps and onboarding creds are documented at:
      https://microsoft.github.io/azure-sql-database-container/getting-started.html

    To run against the public SQL Server 2025 container instead:
      -Image 'mcr.microsoft.com/mssql/server:2025-latest'   (public, no auth)

.PARAMETER RegistryCredsFile
    Path to the token creds file for the Azure SQL preview registry (two lines:
    "Username: <user>" and "Password: <token>"). Resolution: -RegistryCredsFile >
    $env:SQLAI_ACR_CREDS_FILE > c:\temp\azuesqldeveloperpreviewcreds.txt. Read at
    run time, never written into the repo; the password is piped to
    `docker login --password-stdin`.

.PARAMETER ContainerName
    Docker container name. Default: azsql-zavalivesite.

.PARAMETER Port
    Host port to bind the container's SQL (1433) to. Default: 14330
    (avoids colliding with a local Windows SQL Server on 1433).

.PARAMETER SaPassword
    SA password for the container.
    Default: value of $env:SQLAI_SA_PASSWORD. Required.

.PARAMETER Gpu
    GPU mode for the Ollama-in-container path. One of:
      auto (default) — probe the host with `nvidia-smi`. If a GPU is detected,
                        behave like `on`; otherwise behave like `off`.
      on             — pass `--gpus all` to docker run. If GPU init fails,
                        automatically fall back to CPU with a loud warning.
      off            — never request a GPU. Ollama runs CPU-only.
    Requires Docker Desktop with WSL2 GPU support and nvidia-container-toolkit
    in the WSL distro when `on` (or `auto` with a GPU detected).

.PARAMETER Recreate
    Remove an existing container and run a fresh one from the local image, even
    if it is already running. Use to move ports or reset state. Alias: -Force.

.PARAMETER Pull
    Force a fresh image: remove the container AND the local image, then
    `docker pull` (a real re-download, not a "tag is up to date" skip) and run.
    This is how you deterministically pick up an updated preview image.
    Implies -Recreate.

.EXAMPLE
    # Everyday start — running? leave it. stopped? start it. missing? create it.
    .\Start-AzureSqlContainer.ps1

.EXAMPLE
    # Pick up a newer preview image (pull + recreate):
    .\Start-AzureSqlContainer.ps1 -Pull

.EXAMPLE
    $env:SQLAI_SQL_IMAGE = 'mcr.microsoft.com/mssql/server:2025-latest'
    .\Start-AzureSqlContainer.ps1

.EXAMPLE
    # Force CPU even on a GPU laptop (e.g. to baseline timings):
    .\Start-AzureSqlContainer.ps1 -Gpu off

.EXAMPLE
    # Force GPU and fail loudly if prereqs are missing (still falls back to CPU):
    .\Start-AzureSqlContainer.ps1 -Gpu on
#>
[CmdletBinding()]
param(
    [string]$Image = '',
    [string]$ContainerName = 'azsql-zavalivesite',
    [int]$Port = 14330,
    [string]$SaPassword = $env:SQLAI_SA_PASSWORD,
    [ValidateSet('auto','on','off')]
    [string]$Gpu = 'auto',
    # Recreate the container even if one already exists (remove + run fresh from
    # the local image). Use to move ports or reset state. Alias: -Force.
    [Alias('Force')]
    [switch]$Recreate,
    # Pull the image first (refresh :latest) and recreate. This is how you pick
    # up an updated preview image. Implies -Recreate.
    [switch]$Pull,
    # Token credentials file for the Azure SQL preview registry (lines
    # "Username: ..." / "Password: ..."). Never committed to the repo. Override
    # with -RegistryCredsFile or $env:SQLAI_ACR_CREDS_FILE.
    [string]$RegistryCredsFile = ''
)

$ErrorActionPreference = 'Stop'

# The SA password is only needed when we actually (re)create the container; the
# no-op / start paths don't need it. Resolve-SaPassword (below) prompts lazily.

# --- Resolve the registry creds file (param > env var > default path) --------
if (-not $RegistryCredsFile) { $RegistryCredsFile = $env:SQLAI_ACR_CREDS_FILE }
if (-not $RegistryCredsFile) { $RegistryCredsFile = 'c:\temp\azuesqldeveloperpreviewcreds.txt' }

# --- Resolve image (param > env var > Azure SQL preview default) -------------
# Default is the Azure SQL Database preview container. Sign-in + pull steps and
# the onboarding token credentials come from the preview docs:
#   https://microsoft.github.io/azure-sql-database-container/getting-started.html
if (-not $Image) { $Image = $env:SQLAI_SQL_IMAGE }
if (-not $Image) { $Image = 'sqldbpreview-dpgaeqhmgphzd4bk.azurecr.io/azure-sql/db-dev:latest' }

# --- Decide how to authenticate to the registry -----------------------------
$registry = ($Image -split '/', 2)[0]
# The Azure SQL preview registry uses TOKEN auth (docker login -u/-p from the
# onboarding creds file), NOT AAD `az acr login`.
$previewRegistry   = 'sqldbpreview-dpgaeqhmgphzd4bk.azurecr.io'
$isPreviewRegistry = $registry -ieq $previewRegistry
$needsAcrLogin     = ($registry -like '*.azurecr.io') -and (-not $isPreviewRegistry)

function Assert-Command {
    param([string]$Name)
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Required command '$Name' not found in PATH."
    }
}

function Resolve-SaPassword {
    # Return the SA password, prompting (masked) only if none was supplied. Only
    # called on the create/recreate path — a running container is left untouched.
    param([string]$Current)
    if (-not [string]::IsNullOrEmpty($Current)) { return $Current }
    Write-Host "No SA password provided (-SaPassword / `$env:SQLAI_SA_PASSWORD not set)." -ForegroundColor Yellow
    $secure = Read-Host -AsSecureString 'Enter an SA password for the SQL container (min 8 chars: upper, lower, digit, symbol)'
    $pw = [System.Net.NetworkCredential]::new('', $secure).Password
    if ([string]::IsNullOrEmpty($pw)) { throw 'SA password is required.' }
    # Export so downstream steps (Test-AzureSqlConnection, deploy) reuse it.
    $env:SQLAI_SA_PASSWORD = $pw
    Write-Host "SA password captured and exported to `$env:SQLAI_SA_PASSWORD for this session." -ForegroundColor DarkGray
    return $pw
}

function Connect-PreviewRegistry {
    # Token login for the Azure SQL preview ACR. Reads Username/Password from a
    # local creds file (from the preview onboarding — see the docs URL above) and
    # pipes the password via --password-stdin so the secret never lands on the
    # command line, in shell history, or in this repo.
    param(
        [Parameter(Mandatory)][string]$Registry,
        [Parameter(Mandatory)][string]$CredsFile
    )
    if (-not (Test-Path -LiteralPath $CredsFile)) {
        throw @"
Registry credentials file not found: $CredsFile
Create it with two lines (from the Azure SQL preview onboarding):
  Username: <token username>
  Password: <token password>
Docs: https://microsoft.github.io/azure-sql-database-container/getting-started.html
Override the path with -RegistryCredsFile or `$env:SQLAI_ACR_CREDS_FILE.
"@
    }
    $u = $null; $p = $null
    foreach ($line in Get-Content -LiteralPath $CredsFile) {
        if     ($line -match '^\s*Username\s*[:=]\s*(.+?)\s*$') { $u = $Matches[1] }
        elseif ($line -match '^\s*Password\s*[:=]\s*(.+?)\s*$') { $p = $Matches[1] }
    }
    if ([string]::IsNullOrWhiteSpace($u) -or [string]::IsNullOrWhiteSpace($p)) {
        throw "Could not parse 'Username'/'Password' lines from $CredsFile."
    }
    # --password-stdin: the secret is piped in, never passed as an argument.
    $p | docker login $Registry -u $u --password-stdin | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "docker login failed for $Registry (check the creds file)." }
}

function Initialize-Docker {
    # 1) docker on PATH?
    $cmd = Get-Command docker -ErrorAction SilentlyContinue
    if (-not $cmd) {
        # 2) Try the standard Docker Desktop location and add to PATH for this session.
        $candidates = @(
            "$Env:ProgramFiles\Docker\Docker\resources\bin\docker.exe",
            "${Env:ProgramFiles(x86)}\Docker\Docker\resources\bin\docker.exe"
        )
        $found = $candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
        if (-not $found) {
            throw "Docker not found. Install Docker Desktop ('winget install Docker.DockerDesktop') and re-run."
        }
        $Env:Path = (Split-Path $found) + ';' + $Env:Path
    }

    # 3) Engine running? `docker info` exits non-zero when daemon is unreachable.
    docker info 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { return }

    # 4) Start Docker Desktop and wait.
    $desktop = @(
        "$Env:ProgramFiles\Docker\Docker\Docker Desktop.exe",
        "${Env:ProgramFiles(x86)}\Docker\Docker\Docker Desktop.exe"
    ) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    if (-not $desktop) { throw "Docker engine not running and Docker Desktop.exe not found." }

    Write-Host "Docker engine not running. Launching Docker Desktop..." -ForegroundColor Yellow
    Start-Process -FilePath $desktop | Out-Null

    $deadline = (Get-Date).AddMinutes(3)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 3
        docker info 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Write-Host "Docker engine is ready." -ForegroundColor Green
            return
        }
    }
    throw "Docker Desktop did not become ready within 3 minutes."
}

Write-Host "=== Pre-flight checks ===" -ForegroundColor Cyan
Initialize-Docker
Write-Host "docker : $((docker --version))"

# --- Idempotent by default: never disturb a running container ---------------
# Inspect the named container's state up front. Without -Recreate / -Pull:
#   running  -> do nothing        stopped -> start it        missing -> create
$state     = docker inspect -f '{{.State.Running}}' $ContainerName 2>$null
$exists    = ($LASTEXITCODE -eq 0)
$isRunning = $exists -and ("$state".Trim() -eq 'true')
$wantRecreate = [bool]$Recreate -or [bool]$Pull

if ($exists -and -not $wantRecreate) {
    if ($isRunning) {
        Write-Host "`nContainer '$ContainerName' is already running — leaving it as-is." -ForegroundColor Green
        Write-Host "  Pick up a newer image:  -Pull       Rebuild from local image:  -Recreate" -ForegroundColor DarkGray
    }
    else {
        Write-Host "`nContainer '$ContainerName' exists but is stopped — starting it (no recreate)." -ForegroundColor Yellow
        docker start $ContainerName | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "docker start failed for '$ContainerName'." }
    }
    $mapped = docker port $ContainerName 1433 2>$null | Select-Object -First 1
    Write-Host "Container '$ContainerName' is up (mapped: $mapped, user: sa)." -ForegroundColor Green
    Write-Host "Next: .\diagnostics\Test-AzureSqlConnection.ps1   (reads `$env:SQLAI_SA_PASSWORD)"
    return
}

# From here we are creating (missing) or recreating (-Recreate / -Pull).

# --- Remove first on the recreate path --------------------------------------
# -Recreate: remove the container, keep the local image (reuse it).
# -Pull    : remove the container AND the local image, so the pull below is a
#            real re-download (docker won't re-fetch an image it already has).
$removeScript = Join-Path $PSScriptRoot 'Remove-AzureSqlContainer.ps1'
if ($exists) {
    if (Test-Path $removeScript) {
        $what = if ($Pull) { 'container + image' } else { 'container' }
        Write-Host "`nRecreating '$ContainerName' — removing the old $what first..." -ForegroundColor Yellow
        & $removeScript -ContainerName $ContainerName -RemoveImage:$Pull
    }
    else {
        Write-Host "`nRemoving existing container '$ContainerName' (removal script not found)..." -ForegroundColor Yellow
        docker rm -f $ContainerName | Out-Host
        if ($Pull) { docker rmi $Image 2>$null | Out-Host }
    }
}
elseif ($Pull) {
    # No container to remove, but -Pull asked: drop the local image (if present)
    # so the pull below fetches it fresh.
    docker image inspect $Image *>$null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "`n-Pull: removing local image to force a fresh download..." -ForegroundColor Yellow
        docker rmi $Image 2>$null | Out-Host
    }
}

# --- Pull the image unless it's already local (it won't be after a -Pull) ----
docker image inspect $Image *>$null
$imageLocal = ($LASTEXITCODE -eq 0)

if ($imageLocal) {
    Write-Host "Image already exists locally; skipping registry login and pull." -ForegroundColor Green
}
else {
    if ($isPreviewRegistry) {
        Write-Host "`n=== Registry login (Azure SQL preview) ===" -ForegroundColor Cyan
        Write-Host "Registry: $registry (token login from $RegistryCredsFile)" -ForegroundColor DarkGray
        Connect-PreviewRegistry -Registry $registry -CredsFile $RegistryCredsFile
    }
    elseif ($needsAcrLogin) {
        Assert-Command az
        Write-Host "az     : $((az version --output tsv --query '\"azure-cli\"' 2>$null))"

        Write-Host "`n=== Verify az login ===" -ForegroundColor Cyan
        $acct = az account show --output json 2>$null | ConvertFrom-Json
        if (-not $acct) { throw "Not signed in to Azure. Run 'az login' first." }
        Write-Host ("Subscription: {0} ({1})" -f $acct.name, $acct.id)
        Write-Host ("User        : {0}" -f $acct.user.name)

        Write-Host "`n=== ACR login ===" -ForegroundColor Cyan
        $acrName = ($registry -split '\.')[0]
        az acr login -n $acrName | Out-Host
        if ($LASTEXITCODE -ne 0) {
            throw "az acr login failed for '$acrName'. Ensure your account has AcrPull on that registry and VPN/network access is available."
        }
    }
    else {
        Write-Host "Registry '$registry' is public — skipping ACR / az login." -ForegroundColor DarkGray
    }

    Write-Host "`n=== Pulling image ===" -ForegroundColor Cyan
    Write-Host "Image: $Image"
    docker pull $Image | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "docker pull failed." }
}

# SA password is only needed now that we're actually creating the container.
$SaPassword = Resolve-SaPassword -Current $SaPassword

Write-Host "`n=== Running container '$ContainerName' on port $Port ===" -ForegroundColor Cyan
$baseRunArgs = @(
    'run','-d',
    '--name', $ContainerName,
    '-p', "$Port`:1433",
    '-e', 'ACCEPT_EULA=y',
    '-e', "MSSQL_SA_PASSWORD=$SaPassword"
)

# Resolve -Gpu auto by probing the host for an NVIDIA GPU.
$useGpu = $false
switch ($Gpu) {
    'on'  { $useGpu = $true }
    'off' { $useGpu = $false }
    'auto' {
        $nvSmi = Get-Command nvidia-smi -ErrorAction SilentlyContinue
        if ($nvSmi) {
            $gpuList = & nvidia-smi --query-gpu=name --format=csv,noheader 2>$null
            if ($LASTEXITCODE -eq 0 -and $gpuList) {
                $first = ($gpuList -split "`n" | Where-Object { $_ } | Select-Object -First 1).Trim()
                Write-Host "GPU : auto-detected NVIDIA GPU on host ($first) — using --gpus all" -ForegroundColor Green
                $useGpu = $true
            } else {
                Write-Host "GPU : auto — nvidia-smi present but reported no GPU. Running CPU-only." -ForegroundColor DarkGray
            }
        } else {
            Write-Host "GPU : auto — no nvidia-smi on host. Running CPU-only. (Pass -Gpu on to force.)" -ForegroundColor DarkGray
        }
    }
}

$gpuFellBack = $false
$runSucceeded = $false

if ($useGpu) {
    if ($Gpu -eq 'on') {
        Write-Host "GPU : forced on — attempting --gpus all" -ForegroundColor Green
    }
    $gpuRunArgs = $baseRunArgs + @('--gpus','all', $Image)
    # Capture stderr so we can show why GPU init failed if it does.
    $gpuStderrFile = [IO.Path]::GetTempFileName()
    try {
        & docker @gpuRunArgs 2> $gpuStderrFile | Out-Host
        if ($LASTEXITCODE -eq 0) {
            $runSucceeded = $true
        } else {
            $gpuErr = (Get-Content $gpuStderrFile -Raw)
            Write-Host ""
            Write-Host "*** GPU launch FAILED — falling back to CPU so the demo can still run. ***" -ForegroundColor Yellow
            Write-Host "    Docker stderr:" -ForegroundColor Yellow
            if ($gpuErr) { $gpuErr.TrimEnd() -split "`n" | ForEach-Object { Write-Host "      $_" -ForegroundColor Yellow } }
            Write-Host "    Common causes:" -ForegroundColor Yellow
            Write-Host "      * nvidia-container-toolkit not installed in WSL distro" -ForegroundColor Yellow
            Write-Host "      * Docker Desktop GPU support disabled or restart required" -ForegroundColor Yellow
            Write-Host "      * Host NVIDIA driver missing or too old" -ForegroundColor Yellow
            Write-Host "    Verify with: docker run --rm --gpus all nvidia/cuda:12.4.0-base-ubuntu22.04 nvidia-smi" -ForegroundColor Yellow
            # Clean up any half-created container before retrying.
            docker rm -f $ContainerName 2>$null | Out-Null
            $gpuFellBack = $true
        }
    } finally {
        Remove-Item $gpuStderrFile -ErrorAction SilentlyContinue
    }
}

if (-not $runSucceeded) {
    $mode = if ($gpuFellBack) { 'CPU (GPU fallback)' } else { 'CPU' }
    if (-not $useGpu) {
        Write-Host "GPU : disabled — running on $mode. Ollama will run on CPU." -ForegroundColor DarkGray
    }
    $cpuRunArgs = $baseRunArgs + @($Image)
    & docker @cpuRunArgs | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "docker run failed." }
    $runSucceeded = $true
}

if ($gpuFellBack) {
    Write-Host ""
    Write-Host "NOTE: container is up but Ollama is on CPU. Fix the GPU prereqs and re-run with -Gpu on before stage." -ForegroundColor Yellow
}

Write-Host "`nContainer '$ContainerName' started on localhost,$Port (user: sa)." -ForegroundColor Green
Write-Host "Next: .\diagnostics\Test-AzureSqlConnection.ps1 -Port $Port   (reads `$env:SQLAI_SA_PASSWORD)"
Write-Host "Remove: .\container\Remove-AzureSqlContainer.ps1"
