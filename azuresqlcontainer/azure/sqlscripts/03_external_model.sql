/*============================================================================
  SQL and AI for Developers in Action (Azure) — 03_external_model.sql
  -----------------------------------------------------------------------------
  Reference script: the CLOUD embeddings binding — a Managed-Identity
  DATABASE SCOPED CREDENTIAL + the EXTERNAL MODEL that AI_GENERATE_EMBEDDINGS
  resolves. Azure counterpart of the local EXTERNAL MODEL section in
  local/build/sqlscripts/01_schema.sql.

  Runs in ANY client (sqlcmd, SSMS, or the VS Code MSSQL extension) — no
  SQLCMD mode required. Before running, edit the two placeholders inline:
    YOUR-AOAI.openai.azure.com   ->  your Azure OpenAI endpoint host
    YOUR-APIM.azure-api.net      ->  your APIM gateway host (only needed if you
                                     route chat through APIM; see 04a)

  Prereqs (provision these in Azure first):
    - The SQL logical server has a system-assigned managed identity.
    - That MI is granted 'Cognitive Services User' on the Azure OpenAI account.
    - An Azure OpenAI 'text-embedding-3-small' deployment exists.

  MODEL_TYPE must be EMBEDDINGS (the only legal enum value). Chat completions
  are NOT routed through EXTERNAL MODEL — they go via
  sp_invoke_external_rest_endpoint (see 04a_proc_generate_mitigation.sql).
============================================================================*/

-- Azure SQL does not support USE to switch databases; connect to the target
-- database (zavalivesitedb) before running.
GO

/*----------------------------------------------------------------------------
  Idempotency — drop the EXTERNAL MODEL FIRST.

  The DSCs below cannot be dropped while an EXTERNAL MODEL still references
  them (Msg 33270). On a re-run the model already exists, so it must go first.
----------------------------------------------------------------------------*/
IF EXISTS (SELECT 1 FROM sys.external_models WHERE name = N'AoaiTextEmbed3Small')
    DROP EXTERNAL MODEL AoaiTextEmbed3Small;
GO

/*----------------------------------------------------------------------------
  DATABASE SCOPED CREDENTIAL — https://YOUR-AOAI.openai.azure.com  (Managed Identity)

  sp_invoke_external_rest_endpoint (and EXTERNAL MODEL) require the credential
  NAME to match the URL prefix being called, so the credential is named after
  the Azure OpenAI endpoint host.
----------------------------------------------------------------------------*/
IF EXISTS (SELECT 1 FROM sys.database_scoped_credentials WHERE name = N'https://YOUR-AOAI.openai.azure.com')
    DROP DATABASE SCOPED CREDENTIAL [https://YOUR-AOAI.openai.azure.com];
GO

CREATE DATABASE SCOPED CREDENTIAL [https://YOUR-AOAI.openai.azure.com]
    WITH IDENTITY = 'Managed Identity',
         SECRET   = '{"resourceid":"https://cognitiveservices.azure.com"}';
GO
PRINT '>>> DATABASE SCOPED CREDENTIAL [https://YOUR-AOAI.openai.azure.com] created (Managed Identity).';
GO

/*----------------------------------------------------------------------------
  DATABASE SCOPED CREDENTIAL — https://YOUR-APIM.azure-api.net  (Managed Identity)

  Only needed if chat is routed through APIM (see 04a). Same MI, same audience;
  a separate DSC is required because the URL prefix differs. APIM overwrites
  Authorization with its own MI token before forwarding to Azure OpenAI.
----------------------------------------------------------------------------*/
IF EXISTS (SELECT 1 FROM sys.database_scoped_credentials WHERE name = N'https://YOUR-APIM.azure-api.net')
    DROP DATABASE SCOPED CREDENTIAL [https://YOUR-APIM.azure-api.net];
GO

CREATE DATABASE SCOPED CREDENTIAL [https://YOUR-APIM.azure-api.net]
    WITH IDENTITY = 'Managed Identity',
         SECRET   = '{"resourceid":"https://cognitiveservices.azure.com"}';
GO
PRINT '>>> DATABASE SCOPED CREDENTIAL [https://YOUR-APIM.azure-api.net] created (Managed Identity).';
GO

/*----------------------------------------------------------------------------
  EXTERNAL MODEL — AoaiTextEmbed3Small (text-embedding-3-small, 1536-dim)
----------------------------------------------------------------------------*/
CREATE EXTERNAL MODEL AoaiTextEmbed3Small
    AUTHORIZATION dbo
    WITH (
        LOCATION   = 'https://YOUR-AOAI.openai.azure.com/openai/deployments/text-embedding-3-small/embeddings?api-version=2024-10-21',
        API_FORMAT = 'Azure OpenAI',
        MODEL_TYPE = EMBEDDINGS,
        MODEL      = 'text-embedding-3-small',
        CREDENTIAL = [https://YOUR-AOAI.openai.azure.com]
    );
GO
PRINT '>>> EXTERNAL MODEL AoaiTextEmbed3Small created (1536-dim).';
GO

/*----------------------------------------------------------------------------
  Smoke test — round-trip 'smoke test' through Azure OpenAI to prove MI auth +
  endpoint URL + role assignment all work. Fails fast and loud if any link is broken.
----------------------------------------------------------------------------*/
DECLARE @v vector(1536) =
    AI_GENERATE_EMBEDDINGS(N'smoke test' USE MODEL AoaiTextEmbed3Small);

IF @v IS NULL
BEGIN
    RAISERROR('AoaiTextEmbed3Small smoke test returned NULL. Check MI role assignment and endpoint URL.', 16, 1);
    RETURN;
END

PRINT '>>> AoaiTextEmbed3Small smoke test OK.';
GO
