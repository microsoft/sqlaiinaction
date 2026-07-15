/* =======================================================================
   ZavaClinIQ Demo — Clinical Evidence Vector Search Procedure
   SQL Server 2025 + Foundry Local

   Wraps VECTOR_SEARCH() in a stored procedure so application code
   (or the AI care-plan agent) can ask plain-English questions and
   get back the most relevant clinical evidence chunks.

   Pattern:
     1. Embed the prompt with AI_GENERATE_EMBEDDINGS → 1024-dim vector
     2. Call VECTOR_SEARCH (DiskANN, cosine) over content.ChunkEmbedding
     3. JOIN back to content.Chunk + content.Document for text + metadata
     4. Filter inactive docs and apply min similarity threshold
     5. Over-fetch 3x because VECTOR_SEARCH applies post-filtering

   ** FOR DEMONSTRATION – do not execute (already deployed) **
   ======================================================================= */
USE zavacliniq;
GO

CREATE OR ALTER PROCEDURE content.SearchChunksByPrompt_Vector
    @Prompt          NVARCHAR(MAX),
    @TopK            INT    = 3,
    @min_similarity  FLOAT  = 0.3
AS
BEGIN
    SET NOCOUNT ON;

    IF @Prompt IS NULL OR LEN(@Prompt) = 0
    BEGIN
        RAISERROR('Prompt cannot be NULL or empty.', 16, 1);
        RETURN;
    END;

    /* -------------------------------------------------------------
       1) Embed the user prompt via Foundry Local.
          USE MODEL must be a literal identifier.
    ------------------------------------------------------------- */
    DECLARE @QueryEmbedding VECTOR(1024) =
        AI_GENERATE_EMBEDDINGS(@Prompt USE MODEL FoundryLocalEmbeddingModel);

    IF @QueryEmbedding IS NULL
    BEGIN
        RAISERROR('AI_GENERATE_EMBEDDINGS returned NULL. Verify EXTERNAL MODEL, permissions, endpoint.', 16, 1);
        RETURN;
    END;

    /* -------------------------------------------------------------
       2) VECTOR_SEARCH does ANN retrieval first, then JOINs/WHERE
          run as post-filters. Over-fetch 3x so we still return @TopK
          rows after the IsActive and similarity filters.
    ------------------------------------------------------------- */
    DECLARE @FetchN INT = @TopK * 3;

    SELECT TOP (@TopK)
        d.Title,
        d.DocType,
        c.ChunkText,
        s.distance
    FROM VECTOR_SEARCH(
            TABLE      = content.ChunkEmbedding AS ce,
            COLUMN     = Embedding,
            SIMILAR_TO = @QueryEmbedding,
            METRIC     = 'cosine',
            TOP_N      = @FetchN
         ) AS s
    JOIN content.Chunk    c ON ce.ChunkId    = c.ChunkId
    JOIN content.Document d ON c.DocumentId  = d.DocumentId
                           AND d.IsActive    = 1
    WHERE (1 - s.distance) > @min_similarity
    ORDER BY s.distance;
END
GO
