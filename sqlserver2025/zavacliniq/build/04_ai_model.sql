/* ============================================================================
   ZavaClinIQ – Step 4: Register External AI Model

   Registers the Foundry Local embedding endpoint as a SQL Server
   EXTERNAL MODEL. Once registered, T-SQL can call it via:

       AI_GENERATE_EMBEDDINGS(@text USE MODEL FoundryLocalEmbeddingModel)

   Endpoint goes through the Caddy HTTPS reverse proxy:
       https://localhost:8444  ->  Foundry Local embeddings (daemon 127.0.0.1:5273).

   Run against:  zavacliniq
============================================================================ */

USE zavacliniq;
GO

IF EXISTS (SELECT 1 FROM sys.external_models WHERE name = N'FoundryLocalEmbeddingModel')
    DROP EXTERNAL MODEL FoundryLocalEmbeddingModel;
GO

CREATE EXTERNAL MODEL FoundryLocalEmbeddingModel
WITH (
    LOCATION   = 'https://localhost:8444/v1/embeddings',
    API_FORMAT = 'OpenAI',
    MODEL_TYPE = EMBEDDINGS,
    MODEL      = 'qwen3-embedding-0.6b'
);
GO

/* ----------------------------------------------------------------------------
   Fail-fast sanity check.

   Prove AI_GENERATE_EMBEDDINGS actually works through the engine right after
   registration — before step 05 tries to embed all chunks. Assigning the
   result to a VECTOR(1024) variable also validates dimensionality: a wrong-size
   vector fails the assignment, a failed call returns NULL. Deploy runs
   sqlcmd -b, so the sev-16 RAISERROR aborts the whole deploy with a clear
   message instead of surfacing later as an opaque NOT NULL insert error in 05.
---------------------------------------------------------------------------- */
DECLARE @ProbeEmbedding VECTOR(1024);

SELECT @ProbeEmbedding =
    AI_GENERATE_EMBEDDINGS(
        N'ZavaClinIQ embedding endpoint sanity check'
         USE MODEL FoundryLocalEmbeddingModel
    );

IF @ProbeEmbedding IS NULL
    RAISERROR('AI_GENERATE_EMBEDDINGS sanity check FAILED (returned NULL). Verify the Foundry daemon (127.0.0.1:5273), Caddy (https://localhost:8444), the EXTERNAL MODEL, and that Caddy''s root CA is trusted by SQL Server.', 16, 1);
ELSE
    PRINT 'AI_GENERATE_EMBEDDINGS sanity check OK (1024-dim vector returned).';
GO
