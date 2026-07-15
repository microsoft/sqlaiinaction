/* =======================================================================
   ZavaClinIQ Demo — Clinical Evidence Vector Search Building Blocks
   SQL Server 2025 + Foundry Local (qwen3-embedding-0.6b)

   Shows the four key components used to build the clinical evidence
   vector-search pipeline that grounds the AI care-plan agent:

     1. CREATE EXTERNAL MODEL  – register Foundry Local embedding endpoint
     2. VECTOR(1024) column    – store one embedding per chunk
     3. AI_GENERATE_EMBEDDINGS – call Foundry Local to embed each chunk
     4. CREATE VECTOR INDEX    – DiskANN index for fast cosine search

   Foundry Local serves the model on http://127.0.0.1:5273 today (0.10.x runs a
   single daemon for all loaded models on one port).
   Caddy provides HTTPS at https://localhost:8444 (required by SQL Server
   sp_invoke_external_rest_endpoint / AI_GENERATE_EMBEDDINGS).

   ** FOR DEMONSTRATION – do not execute (already deployed) **
   ======================================================================= */
USE zavacliniq;
GO

-- -----------------------------------------------------------------------
-- 1. Register Foundry Local as an EXTERNAL MODEL
--    LOCATION points at the Caddy HTTPS proxy in front of Foundry Local.
-- -----------------------------------------------------------------------
CREATE EXTERNAL MODEL FoundryLocalEmbeddingModel
WITH (
    LOCATION   = 'https://localhost:8444/v1/embeddings',
    API_FORMAT = 'OpenAI',
    MODEL_TYPE = EMBEDDINGS,
    MODEL      = 'qwen3-embedding-0.6b'
);
GO

-- -----------------------------------------------------------------------
-- 2. Embedding table — one VECTOR(1024) per clinical evidence chunk
--    Linked back to content.Chunk (which holds the actual text).
-- -----------------------------------------------------------------------
CREATE TABLE content.ChunkEmbedding
(
    EmbeddingId  INT          IDENTITY PRIMARY KEY CLUSTERED,
    ChunkId      BIGINT       NOT NULL REFERENCES content.Chunk(ChunkId),
    Embedding    VECTOR(1024) NOT NULL
);
GO

-- -----------------------------------------------------------------------
-- 3. Populate embeddings — one Foundry Local call per chunk
--    AI_GENERATE_EMBEDDINGS sends ChunkText to qwen3 and returns a
--    1024-dim vector. The whole knowledge base (~38 chunks) embeds
--    in a couple of seconds on a GPU-equipped edge device.
-- -----------------------------------------------------------------------
INSERT INTO content.ChunkEmbedding (ChunkId, Embedding)
SELECT c.ChunkId,
       AI_GENERATE_EMBEDDINGS(c.ChunkText USE MODEL FoundryLocalEmbeddingModel)
FROM content.Chunk AS c;
GO

-- -----------------------------------------------------------------------
-- 4. DiskANN vector index — fast approximate nearest-neighbour search
--    Required for VECTOR_SEARCH(); cosine metric must match what the
--    search proc passes in.
-- -----------------------------------------------------------------------
CREATE VECTOR INDEX chunk_vector_index
ON content.ChunkEmbedding (Embedding)
WITH (METRIC = 'cosine', TYPE = 'diskann', MAXDOP = 8);
GO
