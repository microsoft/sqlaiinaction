$token = az account get-access-token --scope "https://ai.azure.com/.default" --query accessToken -o tsv
$projectEndpoint = "https://zavafinsqlai.services.ai.azure.com/api/projects/zavafin-loan-agent"
$instructions = Get-Content (Join-Path (Split-Path -Parent $PSScriptRoot) 'loan-scoring-agent\basic-agent-instructions.txt') -Raw
$body = @{ instructions = $instructions } | ConvertTo-Json -Depth 5
$headers = @{ "Content-Type" = "application/json"; "Authorization" = "Bearer $token"; "Foundry-Features" = "AgentEndpoints=V1Preview" }
$result = Invoke-RestMethod -Uri "$projectEndpoint/agents/ZavaFinLoanScoringAgent?api-version=v1" -Method Patch -Headers $headers -Body $body
Write-Host "Agent updated: $($result.name)" -ForegroundColor Green
Write-Host "Instructions: $($result.instructions.Substring(0, [Math]::Min(100, $result.instructions.Length)))..." -ForegroundColor Gray
