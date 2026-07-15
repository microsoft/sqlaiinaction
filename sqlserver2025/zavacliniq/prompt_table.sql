create table care.prompt_table (prompt nvarchar(max), embedding vector(1024));
GO
INSERT INTO care.prompt_table VALUES (N'Bad migraine, blurry vision', AI_GENERATE_EMBEDDINGS (N'Bad migraine, blurry vision' USE MODEL FoundryLocalEmbeddingModel));
GO