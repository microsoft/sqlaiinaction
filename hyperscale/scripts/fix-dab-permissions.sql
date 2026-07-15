/*
    Grant DAB container (zava-loan-mcp) permissions for the AI Gateway credential.
    The proc now calls Phi-4 through the APIM gateway, so the managed identity
    needs REFERENCES on the gateway credential in addition to the AI Services one.
*/

-- Gateway credential (new — for Phi-4 scoring via AI Gateway)
GRANT REFERENCES ON DATABASE SCOPED CREDENTIAL::[https://zavafin-ai-gateway.azure-api.net/] TO [zava-loan-mcp];

-- AI Services credential (existing — for embeddings via FoundryEmbeddingModel)
GRANT REFERENCES ON DATABASE SCOPED CREDENTIAL::[https://zavafinsqlai.cognitiveservices.azure.com/] TO [zava-loan-mcp];

-- Confirm
SELECT dp.name AS Principal, p.class_desc, p.permission_name, p.state_desc,
       OBJECT_NAME(p.major_id) AS ObjectName
FROM sys.database_permissions p
JOIN sys.database_principals dp ON p.grantee_principal_id = dp.principal_id
WHERE dp.name = 'zava-loan-mcp' AND p.permission_name = 'REFERENCES';
GO

PRINT 'Gateway credential permissions granted.'
GO
