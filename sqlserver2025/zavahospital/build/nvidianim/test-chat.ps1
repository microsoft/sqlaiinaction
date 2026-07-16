# test-chat.ps1
# Test the NIM chat completion endpoint over HTTPS at the fixed alias nim-aks.local.
# Requires the hosts entry + trusted cert set up by switch-hostname.ps1 (cluster
# owner) or Join-NimClient.ps1 (additional demo machine).
param(
    [string]$Hostname = 'nim-aks.local'
)

$body = @{
    model    = "meta/llama-3.2-3b-instruct"
    messages = @(
        @{ role = "system"; content = "You are a helpful assistant." }
        @{ role = "user";   content = "What is a vector embedding in one sentence?" }
    )
    max_tokens = 256
} | ConvertTo-Json -Depth 4

Write-Host "Testing chat endpoint at https://$Hostname/v1/chat/completions ..." -ForegroundColor Cyan

$response = Invoke-RestMethod -Uri "https://$Hostname/v1/chat/completions" -Method Post -ContentType "application/json" -Body $body

Write-Host "Model: $($response.model)" -ForegroundColor Green
Write-Host "Finish reason: $($response.choices[0].finish_reason)"
Write-Host ""
Write-Host "Response:"
Write-Host $response.choices[0].message.content
