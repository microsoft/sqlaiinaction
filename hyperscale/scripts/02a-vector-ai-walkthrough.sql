/*
    Demo 3, Step 2a — Vector + AI Building Blocks (Walkthrough Only)
    SQL and AI for Developers in Action — "The Engine Knows: Vector Search + AI Scoring"

    ** THIS SCRIPT IS FOR ON-STAGE WALKTHROUGH ONLY — DO NOT EXECUTE **

    Bob scrolls through and talks to the four key building blocks:
      1. CREATE EXTERNAL MODEL  — register an AI model inside SQL
      2. VECTOR data type        — native vector storage on a column
      3. AI_GENERATE_EMBEDDINGS — turn text into vectors using T-SQL
      4. CREATE VECTOR INDEX     — DiskANN for fast similarity search

    These objects already exist in ZavaLendingDB from the setup scripts.
    This file just puts them in one place for the audience to see.
*/


-- =====================================================================
-- STEP 1: CREATE EXTERNAL MODEL
-- Register a Microsoft Foundry embedding model directly in the database.
-- No external service wiring, no REST glue code — just T-SQL.
-- =====================================================================

CREATE EXTERNAL MODEL [FoundryEmbeddingModel]
WITH (
    LOCATION = 'https://zavafinsqlai.cognitiveservices.azure.com/openai/deployments/text-embedding-3-large/embeddings?api-version=2023-05-15',
    API_FORMAT = 'Azure OpenAI',
    MODEL_TYPE = EMBEDDINGS,
    MODEL = 'text-embedding-3-large',
    CREDENTIAL = [https://zavafinsqlai.cognitiveservices.azure.com/]
);


-- =====================================================================
-- STEP 2: VECTOR DATA TYPE
-- A new native data type in SQL Server. This column stores a
-- 3072-dimension vector in half-precision float16 — 2 bytes per
-- dimension instead of 4. It's a first-class column, just like
-- INT or VARCHAR. You can index it, query it, join on it.
-- =====================================================================

CREATE TABLE dbo.LoanNarrativeEmbeddings
(
    LoanId              BIGINT              NOT NULL PRIMARY KEY,
    NarrativeEmbedding  VECTOR(3072, float16)   NOT NULL,
    GeneratedAt         DATETIME2           NOT NULL DEFAULT SYSUTCDATETIME(),

    CONSTRAINT FK_LoanNarrativeEmbeddings_LoanHistory
        FOREIGN KEY (LoanId) REFERENCES dbo.LoanHistory(LoanId)
);


-- =====================================================================
-- STEP 3: AI_GENERATE_EMBEDDINGS
-- Convert loan narrative text into vectors — entirely inside the engine.
-- No Python. No external pipeline. One INSERT statement.
-- The model we registered in Step 1 does the work.
-- =====================================================================

INSERT INTO dbo.LoanNarrativeEmbeddings (LoanId, NarrativeEmbedding)
SELECT
    lh.LoanId,
    AI_GENERATE_EMBEDDINGS(lh.LoanNarrative USE MODEL FoundryEmbeddingModel)
FROM dbo.LoanHistory lh
WHERE lh.LoanNarrative IS NOT NULL;


-- =====================================================================
-- STEP 4: CREATE VECTOR INDEX (DiskANN)
-- Build a DiskANN approximate nearest-neighbor index on the vectors.
-- Cosine similarity, optimized for high-dimensional embeddings.
-- This is what makes vector search fast at scale.
-- =====================================================================

CREATE VECTOR INDEX IX_LoanNarrativeEmbeddings_Vector
ON dbo.LoanNarrativeEmbeddings(NarrativeEmbedding)
WITH (METRIC = 'cosine', TYPE = 'diskann');
