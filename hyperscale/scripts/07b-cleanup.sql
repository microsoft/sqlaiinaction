-- Demo 3, Step 7b — Cleanup for Vector Search Demo
-- Connection: zavafinsqlserver.database.windows.net / zavalending (PRIMARY)
-- Run this BEFORE 07-vector-search-named-replica.sql to clean up previous demo runs
--
-- Usage (sqlsim):
--   sqlsim.exe -S zavafinsqlserver.database.windows.net -d zavalending -T <token> -i 07b-cleanup.sql -v

PRINT '=== Cleaning up previous demo data (LoanId > 100) ==='
GO

-- Must drop vector index before DML on LoanNarrativeEmbeddings
IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_LoanNarrativeEmbeddings_Vector' AND object_id = OBJECT_ID('dbo.LoanNarrativeEmbeddings'))
BEGIN
    DROP INDEX IX_LoanNarrativeEmbeddings_Vector ON dbo.LoanNarrativeEmbeddings;
    PRINT '  Vector index dropped for cleanup.';
END
GO

DELETE FROM dbo.LoanNarrativeEmbeddings WHERE LoanId > 100;
PRINT '  Cleaned LoanNarrativeEmbeddings.';
GO

DELETE FROM dbo.LoanHistory WHERE LoanId > 100;
PRINT '  Cleaned LoanHistory.';
GO

-- Recreate vector index
CREATE VECTOR INDEX IX_LoanNarrativeEmbeddings_Vector
ON dbo.LoanNarrativeEmbeddings(NarrativeEmbedding)
WITH (metric = 'cosine', type = 'diskann');
PRINT '  Vector index recreated.';
GO

PRINT '=== Cleanup complete ==='
GO
