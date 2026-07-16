-- CREATE EXTERNAL MODEL
CREATE EXTERNAL MODEL [FoundryEmbeddingModel]
WITH (
    LOCATION = 'https://zavafinsqlai.cognitiveservices.azure.com/openai/deployments/text-embedding-3-large/embeddings?api-version=2023-05-15',
    API_FORMAT = 'Azure OpenAI',
    MODEL_TYPE = EMBEDDINGS,
    MODEL = 'text-embedding-3-large',
    CREDENTIAL = [https://zavafinsqlai.cognitiveservices.azure.com/]
);


-- VECTOR data type
CREATE TABLE dbo.LoanNarrativeEmbeddings
(
    LoanId              BIGINT              NOT NULL PRIMARY KEY,
    NarrativeEmbedding  VECTOR(3072, float16)   NOT NULL,
    GeneratedAt         DATETIME2           NOT NULL DEFAULT SYSUTCDATETIME(),

    CONSTRAINT FK_LoanNarrativeEmbeddings_LoanHistory
        FOREIGN KEY (LoanId) REFERENCES dbo.LoanHistory(LoanId)
);


-- AI_GENERATE_EMBEDDINGS
INSERT INTO dbo.LoanNarrativeEmbeddings (LoanId, NarrativeEmbedding)
SELECT
    lh.LoanId,
    AI_GENERATE_EMBEDDINGS(lh.LoanNarrative USE MODEL FoundryEmbeddingModel)
FROM dbo.LoanHistory lh
WHERE lh.LoanNarrative IS NOT NULL;


-- CREATE VECTOR INDEX (DiskANN)
CREATE VECTOR INDEX IX_LoanNarrativeEmbeddings_Vector
ON dbo.LoanNarrativeEmbeddings(NarrativeEmbedding)
WITH (METRIC = 'cosine', TYPE = 'diskann');
