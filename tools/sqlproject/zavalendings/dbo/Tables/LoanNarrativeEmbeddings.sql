CREATE TABLE [dbo].[LoanNarrativeEmbeddings] (
    [LoanId]             BIGINT                NOT NULL,
    [NarrativeEmbedding] VECTOR(3072, FLOAT16) NOT NULL,
    [GeneratedAt]        DATETIME2 (7)         DEFAULT (sysutcdatetime()) NOT NULL,
    PRIMARY KEY CLUSTERED ([LoanId] ASC),
    CONSTRAINT [FK_LoanNarrativeEmbeddings_LoanHistory] FOREIGN KEY ([LoanId]) REFERENCES [dbo].[LoanHistory] ([LoanId])
);


GO

CREATE VECTOR INDEX [IX_LoanNarrativeEmbeddings_Vector]
    ON [dbo].[LoanNarrativeEmbeddings] ([NarrativeEmbedding]) WITH (METRIC = 'COSINE');


GO

