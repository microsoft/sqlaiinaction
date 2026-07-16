/*
    Vector Index Benchmark — Table Setup
    Creates a simple table with 1M random vector rows (VECTOR(3072, float16)).
    
    Run this on BOTH databases (old build and new build) before populating.
    
    Usage with sqlsim:
      .\build\x64\Release\sqlsim.exe -S <server> -d <database> -E -i setup-table.sql -v
*/

-- Drop existing table if re-running
IF OBJECT_ID('dbo.VectorBench', 'U') IS NOT NULL
BEGIN
    -- Drop vector index first if it exists
    IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_VectorBench_Vec' AND object_id = OBJECT_ID('dbo.VectorBench'))
        DROP INDEX IX_VectorBench_Vec ON dbo.VectorBench;
    DROP TABLE dbo.VectorBench;
    PRINT 'Dropped existing VectorBench table.';
END
GO

CREATE TABLE dbo.VectorBench (
    Id   INT IDENTITY(1,1) PRIMARY KEY,
    Vec  VECTOR(3072, float16) NOT NULL
);
GO

PRINT 'Created dbo.VectorBench (VECTOR(3072, float16)).';
PRINT 'Next: Run populate-vectors.py to insert 1M rows.';
GO
