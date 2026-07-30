CREATE EXTERNAL MODEL [FoundryEmbeddingModel]
    AUTHORIZATION [dbo]
WITH (
    LOCATION = N'https://zavafinai.cognitiveservices.azure.com/openai/deployments/text-embedding-3-large/embeddings?api-version=2023-05-15',
    API_FORMAT = N'Azure OpenAI',
    MODEL_TYPE = EMBEDDINGS,
    MODEL = N'text-embedding-3-large',
    CREDENTIAL = [https://zavafinai.cognitiveservices.azure.com/]
);
GO

