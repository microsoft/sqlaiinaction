/* ============================================================================
   ZavaClinIQ – Step 10: Build Verification (10_verify.sql)

   Read-only post-deploy gate, run as the final deploy step against zavacliniq.
   Asserts every object and seed set the earlier scripts should have produced.
   On any failure it RAISERRORs at severity 16 so `sqlcmd -b` returns a
   non-zero exit code and Deploy-ZavaClinIQ.ps1 stops.

   No USE statement — relies on -d / connection context (Azure SQL compatible).
============================================================================ */
SET NOCOUNT ON;

DECLARE @fail int = 0;
DECLARE @docs int, @chunks int, @emb int, @clinics int, @states int, @vitals int;

SELECT @docs    = COUNT(*) FROM content.Document;
SELECT @chunks  = COUNT(*) FROM content.Chunk;
SELECT @emb     = COUNT(*) FROM content.ChunkEmbedding WHERE Embedding IS NOT NULL;
SELECT @clinics = COUNT(*) FROM org.Clinics;
SELECT @states  = COUNT(*) FROM ref.States;
SELECT @vitals  = COUNT(*) FROM care.PatientVitals;

-- 1) Clinical evidence corpus present (feeds the embedding pipeline)
IF @docs > 0   PRINT 'PASS  content.Document          = ' + CONVERT(varchar,@docs);
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  content.Document is empty'; END

IF @chunks > 0 PRINT 'PASS  content.Chunk             = ' + CONVERT(varchar,@chunks);
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  content.Chunk is empty'; END

-- 2) Embeddings generated for every chunk (proves 05 fully ran against Foundry Local)
IF @chunks > 0 AND @emb = @chunks
    PRINT 'PASS  embeddings populated      = ' + CONVERT(varchar,@emb) + ' / ' + CONVERT(varchar,@chunks);
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  embeddings ' + CONVERT(varchar,@emb) + ' != chunks ' + CONVERT(varchar,@chunks); END

-- 3) External embedding model registered
IF EXISTS (SELECT 1 FROM sys.external_models WHERE name = N'FoundryLocalEmbeddingModel')
    PRINT 'PASS  EXTERNAL MODEL FoundryLocalEmbeddingModel';
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  EXTERNAL MODEL FoundryLocalEmbeddingModel missing'; END

-- 4) Vector index built (sys.vector_indexes — SQL Server 2025)
IF EXISTS (SELECT 1 FROM sys.vector_indexes WHERE name = N'chunk_vector_index')
    PRINT 'PASS  VECTOR INDEX chunk_vector_index';
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  VECTOR INDEX chunk_vector_index missing'; END

-- 5) Stored procedures
IF OBJECT_ID('content.SearchChunksByPrompt_Vector','P') IS NOT NULL
    PRINT 'PASS  PROC content.SearchChunksByPrompt_Vector';
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  PROC content.SearchChunksByPrompt_Vector missing'; END

IF OBJECT_ID('care.usp_ai_agent_care_plan','P') IS NOT NULL
    PRINT 'PASS  PROC care.usp_ai_agent_care_plan';
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  PROC care.usp_ai_agent_care_plan missing'; END

-- 6) Operational seed data (clinics, states, patient vitals)
IF @clinics > 0 PRINT 'PASS  org.Clinics               = ' + CONVERT(varchar,@clinics);
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  org.Clinics is empty'; END

IF @states > 0  PRINT 'PASS  ref.States                = ' + CONVERT(varchar,@states);
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  ref.States is empty'; END

IF @vitals > 0  PRINT 'PASS  care.PatientVitals        = ' + CONVERT(varchar,@vitals);
ELSE BEGIN SET @fail += 1; PRINT 'FAIL  care.PatientVitals is empty'; END

IF @fail > 0
    RAISERROR('ZavaClinIQ verification FAILED: %d check(s) did not pass.', 16, 1, @fail);
ELSE
    PRINT '=== ZavaClinIQ verification PASSED - all checks green. ===';
GO
