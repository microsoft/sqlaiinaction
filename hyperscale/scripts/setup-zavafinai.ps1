<#
    Setup Azure AI Services Resource for ZavaFin Demo
    
    Creates an Azure AI Services resource named 'zavafinai' in eastus2
    with a custom domain (https://zavafinai.cognitiveservices.azure.com/)
    and deploys two models:
      1. text-embedding-3-large  (embeddings for vector search)
      2. Phi-4                   (LLM for AI loan scoring)
    
    Prerequisites:
      - Azure CLI installed and logged in
      - Resource group 'zavafinrg' already exists
    
    Subscription: fa58cf66-caaf-4ba9-875d-f310d3694845
                  (DS-SQLDB-SQLAzurePMDemos_ajayj_COGS_42477)
    
    Usage:
      .\setup-zavafinai.ps1
      .\setup-zavafinai.ps1 -Force    # Delete and recreate from scratch
#>

param(
    [switch]$Force  # Delete and recreate the resource from scratch
)

$ErrorActionPreference = 'Stop'

$subscriptionId = 'fa58cf66-caaf-4ba9-875d-f310d3694845'
$resourceName   = 'zavafinai'
$resourceGroup  = 'zavafinrg'
$location       = 'eastus2'
$kind           = 'AIServices'       # AIServices gives cognitiveservices.azure.com endpoint
$sku            = 'S0'
$customDomain   = 'zavafinai'        # => https://zavafinai.cognitiveservices.azure.com/

# Model deployments
$models = @(
    @{
        DeploymentName = 'text-embedding-3-large'
        ModelName      = 'text-embedding-3-large'
        ModelVersion   = '1'
        ModelFormat    = 'OpenAI'
        SkuName        = 'Standard'
        SkuCapacity    = 1
    },
    @{
        DeploymentName = 'Phi-4'
        ModelName      = 'Phi-4'
        ModelVersion   = '7'
        ModelFormat    = 'Microsoft'
        SkuName        = 'GlobalStandard'
        SkuCapacity    = 1
    }
)

$totalSteps = 5 + $models.Count  # Steps: subscription, cleanup, create, keys, N models, test

Write-Host "=== ZavaFin AI Services Setup ===" -ForegroundColor Cyan
Write-Host ""

# ── Step 1: Set subscription ──
Write-Host "[1/$totalSteps] Setting subscription..." -ForegroundColor Yellow
az account set --subscription $subscriptionId
if ($LASTEXITCODE -ne 0) {
    Write-Host "  ERROR: Failed to set subscription. Run 'az login' first." -ForegroundColor Red
    exit 1
}
$sub = az account show --query "{name:name, id:id}" -o json | ConvertFrom-Json
Write-Host "  Subscription: $($sub.name)"
Write-Host "  ID: $($sub.id)"
Write-Host ""

# ── Step 2: Force cleanup (if -Force specified) ──
if ($Force) {
    Write-Host "[2/$totalSteps] Force cleanup requested..." -ForegroundColor Yellow
    
    # Delete deployments
    $deps = az cognitiveservices account deployment list `
        --name $resourceName --resource-group $resourceGroup `
        --query "[].name" -o json 2>$null | ConvertFrom-Json
    foreach ($dep in $deps) {
        Write-Host "  Deleting deployment '$dep'..."
        az cognitiveservices account deployment delete `
            --name $resourceName --resource-group $resourceGroup `
            --deployment-name $dep --output none 2>$null
    }
    
    # Delete resource
    az cognitiveservices account delete `
        --name $resourceName --resource-group $resourceGroup `
        --output none 2>$null
    
    # Purge soft-deleted resource
    az cognitiveservices account purge `
        --name $resourceName --resource-group $resourceGroup `
        --location $location --output none 2>$null
    
    Write-Host "  Cleanup complete." -ForegroundColor Green
    Write-Host ""
} else {
    Write-Host "[2/$totalSteps] Skipping cleanup (use -Force to delete and recreate)." -ForegroundColor DarkGray
    Write-Host ""
}

# ── Step 3: Create resource ──
Write-Host "[3/$totalSteps] Checking if '$resourceName' exists..." -ForegroundColor Yellow
$existing = az cognitiveservices account show `
    --name $resourceName --resource-group $resourceGroup `
    -o json 2>$null | ConvertFrom-Json

if ($existing) {
    Write-Host "  Resource already exists." -ForegroundColor Green
    Write-Host "  Endpoint: $($existing.properties.endpoint)"
    Write-Host "  Kind:     $($existing.kind)"
    Write-Host "  Location: $($existing.location)"
} else {
    Write-Host "  Creating $kind resource '$resourceName' in $location with custom domain '$customDomain'..."
    az cognitiveservices account create `
        --name $resourceName `
        --resource-group $resourceGroup `
        --kind $kind `
        --sku $sku `
        --location $location `
        --custom-domain $customDomain `
        --yes `
        --output none
    
    if ($LASTEXITCODE -ne 0) {
        Write-Host "  ERROR: Failed to create resource." -ForegroundColor Red
        Write-Host "  Check permissions, region availability, and whether the custom domain is taken." -ForegroundColor Red
        exit 1
    }
    Write-Host "  Resource created." -ForegroundColor Green
}
Write-Host ""

# ── Step 4: Get endpoint and key ──
Write-Host "[4/$totalSteps] Retrieving endpoint and API key..." -ForegroundColor Yellow
$endpoint = az cognitiveservices account show `
    --name $resourceName --resource-group $resourceGroup `
    --query "properties.endpoint" -o tsv
$apiKey = az cognitiveservices account keys list `
    --name $resourceName --resource-group $resourceGroup `
    --query "key1" -o tsv

Write-Host "  Endpoint: $endpoint"
Write-Host "  API Key:  $($apiKey.Substring(0,8))..."
Write-Host ""

# ── Steps 5+: Deploy models ──
$stepNum = 5
foreach ($model in $models) {
    Write-Host "[$stepNum/$totalSteps] Deploying model '$($model.DeploymentName)'..." -ForegroundColor Yellow
    
    $existingDep = az cognitiveservices account deployment show `
        --name $resourceName --resource-group $resourceGroup `
        --deployment-name $model.DeploymentName `
        -o json 2>$null | ConvertFrom-Json

    if ($existingDep) {
        Write-Host "  Deployment '$($model.DeploymentName)' already exists." -ForegroundColor Green
    } else {
        $deployArgs = @(
            'cognitiveservices', 'account', 'deployment', 'create',
            '--name', $resourceName,
            '--resource-group', $resourceGroup,
            '--deployment-name', $model.DeploymentName,
            '--model-name', $model.ModelName,
            '--model-format', $model.ModelFormat,
            '--sku-capacity', $model.SkuCapacity,
            '--sku-name', $model.SkuName,
            '--output', 'none'
        )
        # Only add --model-version if specified (some models use latest)
        if ($model.ModelVersion) {
            $deployArgs += @('--model-version', $model.ModelVersion)
        }
        
        & az @deployArgs

        if ($LASTEXITCODE -ne 0) {
            Write-Host "  ERROR: Failed to deploy '$($model.DeploymentName)'. Check quota and availability." -ForegroundColor Red
            Write-Host "  Continuing with remaining deployments..." -ForegroundColor Yellow
        } else {
            Write-Host "  Model '$($model.DeploymentName)' deployed." -ForegroundColor Green
        }
    }
    Write-Host ""
    $stepNum++
}

# ── Final step: Test the embedding endpoint ──
Write-Host "[$totalSteps/$totalSteps] Testing embedding endpoint..." -ForegroundColor Yellow
$embeddingDeployment = 'text-embedding-3-large'
$testUrl = "${endpoint}openai/deployments/${embeddingDeployment}/embeddings?api-version=2023-05-15"
Write-Host "  URL: $testUrl"

try {
    $response = Invoke-RestMethod -Uri $testUrl `
        -Method Post `
        -Headers @{ "api-key" = $apiKey } `
        -ContentType "application/json" `
        -Body '{"input":"test embedding"}'
    
    $dims = $response.data[0].embedding.Count
    Write-Host "  SUCCESS: Got embedding with $dims dimensions." -ForegroundColor Green
} catch {
    Write-Host "  WARNING: Test call failed: $($_.Exception.Message)" -ForegroundColor Yellow
    Write-Host "  The deployment may still be provisioning. Try again in a minute." -ForegroundColor Yellow
}

Write-Host ""
Write-Host "=== Setup Complete ===" -ForegroundColor Cyan
Write-Host ""
Write-Host "Resource:              $resourceName" -ForegroundColor White
Write-Host "Endpoint:              $endpoint" -ForegroundColor White
Write-Host "API Key:               $apiKey" -ForegroundColor White
Write-Host "Embedding deployment:  text-embedding-3-large" -ForegroundColor White
Write-Host "LLM deployment:        Phi-4" -ForegroundColor White
Write-Host ""
Write-Host "Embeddings URL:" -ForegroundColor White
Write-Host "  ${endpoint}openai/deployments/text-embedding-3-large/embeddings?api-version=2023-05-15" -ForegroundColor White
Write-Host ""
Write-Host "Phi-4 Chat URL:" -ForegroundColor White
Write-Host "  ${endpoint}openai/deployments/Phi-4/chat/completions?api-version=2024-08-01-preview" -ForegroundColor White
Write-Host ""
Write-Host "SQL credential command:" -ForegroundColor White
Write-Host "  CREATE DATABASE SCOPED CREDENTIAL [${endpoint}]" -ForegroundColor Gray
Write-Host "  WITH IDENTITY = 'HTTPEndpointHeaders'," -ForegroundColor Gray
Write-Host "       SECRET = '{`"api-key`": `"$apiKey`"}';" -ForegroundColor Gray
