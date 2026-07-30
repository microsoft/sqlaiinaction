-- File: Security/Keys/DatabaseMasterKey.sql
CREATE MASTER KEY ENCRYPTION BY PASSWORD = '$(DatabaseMasterKeyPassword)';
GO

-- File: Security/DatabaseScopedCredentials/FoundryEmbeddingCredential.sql
CREATE DATABASE SCOPED CREDENTIAL [https://zavafinai.cognitiveservices.azure.com/]
WITH
    IDENTITY = N'HTTPEndpointHeaders',
    SECRET = N'{"api-key":"$(FoundryApiKey)"}';
GO