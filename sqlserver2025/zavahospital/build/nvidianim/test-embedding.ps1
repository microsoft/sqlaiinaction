# test-embedding.ps1
# Test the NIM embedding endpoint over HTTPS at the fixed alias nim-aks.local.
# Requires the hosts entry + trusted cert set up by switch-hostname.ps1 (cluster
# owner) or Join-NimClient.ps1 (additional demo machine).
param(
    [string]$Hostname = 'nim-aks.local'
)

$body = @{
    input = "mountain bike for rugged terrain"
    model = "nvidia/nv-embedqa-e5-v5"
    input_type = "query"
} | ConvertTo-Json

Write-Host "Testing embedding endpoint at https://$Hostname/v1/embeddings ..." -ForegroundColor Cyan

$response = Invoke-RestMethod -Uri "https://$Hostname/v1/embeddings" -Method Post -ContentType "application/json" -Body $body

Write-Host "Model: $($response.model)" -ForegroundColor Green
Write-Host "Embedding dimension: $($response.data[0].embedding.Count)"
Write-Host "First 10 values: $($response.data[0].embedding[0..9] -join ', ')"
