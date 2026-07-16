/* ============================================================================
   ZavaClinIQ – Step 6: Create Vector Index

   Build the DiskANN cosine vector index on content.ChunkEmbedding(Embedding).
   Requires PREVIEW_FEATURES = ON (set on the database in 01_database.sql) and
   QUOTED_IDENTIFIER ON (sqlcmd -I).

   Run against:  zavacliniq
============================================================================ */
CREATE VECTOR INDEX chunk_vector_index
ON content.ChunkEmbedding(Embedding)
WITH (METRIC = 'cosine', TYPE = 'diskann', MAXDOP = 8);
GO