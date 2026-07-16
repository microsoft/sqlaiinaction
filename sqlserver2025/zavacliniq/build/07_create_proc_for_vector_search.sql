/* ============================================================================
   ZavaClinIQ – Step 7: Vector Search Procedure

   Create content.SearchChunksByPrompt_Vector — embeds the prompt, runs an ANN
   search over content.ChunkEmbedding, and post-filters (3x over-fetch to
   compensate for JOIN/WHERE applied after retrieval).

   Run against:  zavacliniq
============================================================================ */
CREATE OR ALTER PROCEDURE content.SearchChunksByPrompt_Vector
    @Prompt              NVARCHAR(MAX),
    @TopK                INT            = 3,
    @min_similarity      FLOAT          = 0.3
AS
BEGIN
    SET NOCOUNT ON;

    IF @Prompt IS NULL OR LEN(@Prompt) = 0
    BEGIN
        RAISERROR('Prompt cannot be NULL or empty.', 16, 1);
        RETURN;
    END;

   -------------------------------------------------------------
    -- 1) Generate the query embedding
    -- NOTE: USE MODEL must be a literal identifier; bracket if needed.
    -------------------------------------------------------------
    DECLARE @QueryEmbedding VECTOR(1024);

    SELECT @QueryEmbedding =
        AI_GENERATE_EMBEDDINGS(
            @Prompt
             USE MODEL FoundryLocalEmbeddingModel
        );

    IF @QueryEmbedding IS NULL
    BEGIN
        RAISERROR('AI_GENERATE_EMBEDDINGS returned NULL. Verify EXTERNAL MODEL, permissions, endpoint.', 16, 1);
        RETURN;
    END;

    -- vector_search uses post-filtering: JOINs and WHERE run AFTER ANN retrieval.
    -- Over-fetch to compensate for rows lost to isActive and min_similarity filters.
    DECLARE @FetchN INT = @TopK * 3;

    SELECT TOP (@TopK) d.Title, d.DocType, c.ChunkText, s.distance
    FROM vector_search(
	table = content.ChunkEmbedding as ce,
	column = Embedding,
	similar_to = @QueryEmbedding,
	metric = 'cosine',
	top_n = @FetchN
	) as s
    JOIN content.Chunk c
    ON ce.ChunkId = c.ChunkId
    JOIN content.Document d
    ON c.DocumentId = d.DocumentId
    AND d.isActive = 1
    WHERE (1-s.distance) > @min_similarity
    ORDER by s.distance;
END;
GO