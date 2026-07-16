/* ============================================================================
   ZavaClinIQ – Step 5: Generate Embeddings

   Populate content.ChunkEmbedding with a 1024-dim vector per chunk via
   AI_GENERATE_EMBEDDINGS (calls Foundry Local through the Caddy HTTPS proxy).
   Foundry Local must be running before this runs.

   Run against:  zavacliniq
============================================================================ */
INSERT INTO content.ChunkEmbedding
SELECT c.ChunkId, AI_GENERATE_EMBEDDINGS (c.ChunkText USE MODEL FoundryLocalEmbeddingModel)
FROM content.Chunk c
GO