/*
    Quick test: Call Phi-4 through the AI Gateway
    Verifies APIM -> managed identity -> Azure AI Services -> Phi-4
*/

-- Create gateway credential if not exists
IF EXISTS (SELECT 1 FROM sys.database_scoped_credentials WHERE name = 'https://zavafin-ai-gateway.azure-api.net/')
    DROP DATABASE SCOPED CREDENTIAL [https://zavafin-ai-gateway.azure-api.net/];
GO

CREATE DATABASE SCOPED CREDENTIAL [https://zavafin-ai-gateway.azure-api.net/]
WITH IDENTITY = 'HTTPEndpointHeaders',
     SECRET = '{"Ocp-Apim-Subscription-Key": "<APIM_SUBSCRIPTION_KEY>"}';
GO

PRINT '=== Testing Phi-4 through AI Gateway ==='
DECLARE @response NVARCHAR(MAX), @retval INT;
DECLARE @start DATETIME2 = SYSUTCDATETIME();

EXEC @retval = sp_invoke_external_rest_endpoint
    @url = 'https://zavafin-ai-gateway.azure-api.net/openai/deployments/Phi-4/chat/completions?api-version=2024-08-01-preview',
    @method = 'POST',
    @credential = [https://zavafin-ai-gateway.azure-api.net/],
    @payload = '{"messages":[{"role":"user","content":"Say hello in exactly 5 words"}],"max_tokens":50,"temperature":0.1}',
    @timeout = 30,
    @response = @response OUTPUT;

SELECT 
    @retval AS ReturnCode,
    DATEDIFF(MILLISECOND, @start, SYSUTCDATETIME()) AS LatencyMs,
    JSON_VALUE(@response, '$.result.choices[0].message.content') AS ModelResponse,
    JSON_VALUE(@response, '$.result.usage.prompt_tokens') AS PromptTokens,
    JSON_VALUE(@response, '$.result.usage.completion_tokens') AS CompletionTokens,
    CASE @retval 
        WHEN 0 THEN 'SUCCESS: Gateway -> Phi-4 working'
        ELSE 'FAILED: ' + LEFT(ISNULL(@response, 'NULL'), 300)
    END AS Status;
GO

PRINT '=== Test complete ==='
GO
