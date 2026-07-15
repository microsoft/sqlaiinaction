/* =======================================================================
   ZavaClinIQ Demo — Security & Prerequisites for AI on the Edge
   SQL Server 2025 + Foundry Local

   You just saw the building blocks (CREATE EXTERNAL MODEL,
   AI_GENERATE_EMBEDDINGS, VECTOR INDEX). None of that runs unless
   the engine has been explicitly opened up — and even then, it
   should be opened the *minimum* amount required.

   Four trust layers that make this a "trustworthy AI" demo:

     1. Server switch ........... sp_configure 'external rest endpoint enabled'
                                   (off by default in SQL 2025)
     2. Transport ............... HTTPS + TLS only (Caddy proxy in front
                                   of Foundry Local; root CA imported into
                                   the SQL host trust store)
     3. Object-level GRANTs ..... CREATE / ALTER ANY EXTERNAL MODEL for
                                   the owner role; only EXECUTE on the
                                   specific model for the runtime role
     4. Data residency .......... LOCATION = https://localhost — no PHI
                                   leaves the edge device (Dell AX +
                                   Azure Local). Verifiable from the
                                   catalog view.

   ** FOR DEMONSTRATION – do not execute (already configured) **
   ======================================================================= */

-- -----------------------------------------------------------------------
-- 1. Server-level switch: external REST is OFF by default in SQL 2025.
--    AI_GENERATE_EMBEDDINGS against an OpenAI-format EXTERNAL MODEL
--    uses the same plumbing as sp_invoke_external_rest_endpoint, so
--    this switch is required for the building blocks in script 01 to
--    actually reach Foundry Local.
-- -----------------------------------------------------------------------
EXEC sp_configure 'show advanced options', 1;
RECONFIGURE;

EXEC sp_configure 'external rest endpoint enabled', 1;
RECONFIGURE;
GO

USE zavacliniq;
GO

-- -----------------------------------------------------------------------
-- 2. Transport: HTTPS + TLS only.
--      Foundry Local listens on plain HTTP (single daemon on 127.0.0.1:5273).
--      Caddy fronts it with a locally-trusted cert:
--          https://localhost:8444 → embeddings  (→ 127.0.0.1:5273)
--          https://localhost:8445 → chat        (→ 127.0.0.1:5273)
--      Caddy's root CA is imported into the SQL host trust store, so
--      sp_invoke_external_rest_endpoint accepts the cert.
--      No HTTP, no self-signed bypass — TLS validation is mandatory.
-- -----------------------------------------------------------------------

-- -----------------------------------------------------------------------
-- 3. Object-level GRANTs (least privilege).
--    A care-plan service account does NOT need CREATE EXTERNAL MODEL —
--    only EXECUTE on the specific model it is allowed to use.
-- -----------------------------------------------------------------------

-- DBA / model owner (one-time, during deployment):
GRANT CREATE EXTERNAL MODEL     TO [role_ai_model_admin];
GRANT ALTER ANY EXTERNAL MODEL  TO [role_ai_model_admin];

-- Application / agent identity (runtime):
GRANT EXECUTE    ON EXTERNAL MODEL::FoundryLocalEmbeddingModel TO [role_content_reader];
GRANT REFERENCES ON EXTERNAL MODEL::FoundryLocalEmbeddingModel TO [role_content_reader];

-- Verify what's registered and who owns it:
SELECT em.name        AS model_name,
       em.api_format,
       em.model_type,
       em.location,
       p.name         AS owner_principal
FROM sys.external_models      AS em
JOIN sys.database_principals  AS p ON em.principal_id = p.principal_id;
GO

-- -----------------------------------------------------------------------
-- 4. Data residency: every endpoint LOCATION starts with https://localhost.
--    No PHI leaves the edge box. This query must return zero rows.
-- -----------------------------------------------------------------------
SELECT name, location
FROM sys.external_models
WHERE location NOT LIKE 'https://localhost%';
GO
