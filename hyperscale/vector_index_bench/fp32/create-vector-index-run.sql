/*
    Vector Index Benchmark (FP32) — Create DiskANN Vector Index (TIMED)
    
    Creates a DiskANN vector index on the VectorBench table and measures
    the time it takes. Compares localhost vs Azure SQL DB performance
    with full-precision float32 vectors (1536 dimensions).
    
    Run this AFTER populate-vectors.py has inserted 1M rows.
    
    Usage with sqlsim:
      .\build\x64\Release\sqlsim.exe -S <server> -d <database> -E -i create-vector-index.sql -v
*/

-- Verify row count first
DECLARE @rowCount BIGINT;
SELECT @rowCount = COUNT(*) FROM dbo.VectorBench;
PRINT 'VectorBench row count: ' + FORMAT(@rowCount, 'N0');

IF @rowCount < 1000000
BEGIN
    PRINT 'WARNING: Expected 1,000,000 rows. Populate first with populate-vectors.py.';
END
GO

-- Drop existing index if re-running
IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_VectorBench_Vec' AND object_id = OBJECT_ID('dbo.VectorBench'))
BEGIN
    DROP INDEX IX_VectorBench_Vec ON dbo.VectorBench;
    PRINT 'Dropped existing vector index.';
END
GO

-- Time the vector index creation
PRINT '=== Creating DiskANN vector index on 1M vectors (1536-dim, float32) ==='
PRINT 'Start time: ' + CONVERT(NVARCHAR(30), SYSUTCDATETIME(), 126);
GO

DECLARE @start DATETIME2 = SYSUTCDATETIME();

CREATE VECTOR INDEX IX_VectorBench_Vec
ON dbo.VectorBench(Vec)
WITH (metric = 'cosine', type = 'diskann', MAXDOP = 16);

DECLARE @end DATETIME2 = SYSUTCDATETIME();
DECLARE @durationSec DECIMAL(10,2) = DATEDIFF(MILLISECOND, @start, @end) / 1000.0;
DECLARE @durationMin DECIMAL(10,2) = @durationSec / 60.0;

-- Compute index size via internal tables
-- Vector indexes use three internal table types:
--   30 = Edge table            (HNSW neighbor graph edges)
--   31 = Quantization table    (compressed vector data)
--   32 = Watermark table       (index build progress/state)
DECLARE @indexSizeMB DECIMAL(10,2);
DECLARE @indexSizeGB DECIMAL(10,3);
SELECT 
    @indexSizeMB = CAST(SUM(au.total_pages) * 8.0 / 1024.0 AS DECIMAL(10,2)),
    @indexSizeGB = CAST(SUM(au.total_pages) * 8.0 / 1024.0 / 1024.0 AS DECIMAL(10,3))
FROM sys.indexes i
JOIN sys.internal_tables it 
    ON it.parent_id = i.object_id
    AND it.internal_type IN (30, 31, 32)
JOIN sys.partitions p 
    ON p.object_id = it.object_id
JOIN sys.allocation_units au 
    ON au.container_id = p.hobt_id
WHERE i.name = 'IX_VectorBench_Vec'
  AND i.object_id = OBJECT_ID('dbo.VectorBench');

PRINT '';
PRINT '=== Vector Index Creation Complete ===';
PRINT 'Duration: ' + CAST(@durationSec AS NVARCHAR) + ' seconds (' + CAST(@durationMin AS NVARCHAR) + ' minutes)';
PRINT 'Index Size: ' + CAST(@indexSizeMB AS NVARCHAR) + ' MB (' + CAST(@indexSizeGB AS NVARCHAR) + ' GB)';
PRINT 'End time: ' + CONVERT(NVARCHAR(30), SYSUTCDATETIME(), 126);

-- Machine-parseable markers for benchmark orchestration script
PRINT 'BENCH_BUILD_SECONDS:' + CAST(@durationSec AS NVARCHAR(20));
PRINT 'BENCH_INDEX_SIZE_MB:' + CAST(@indexSizeMB AS NVARCHAR(20));

-- Structured result for display
SELECT 
    @durationSec AS BuildTimeSeconds,
    @durationMin AS BuildTimeMinutes,
    @indexSizeMB AS IndexSizeMB,
    @indexSizeGB AS IndexSizeGB,
    FORMAT(SYSUTCDATETIME(), 'yyyy-MM-ddTHH:mm:ss.fffZ') AS Timestamp;
GO

-- Verify the index exists
SELECT 
    i.name AS IndexName,
    i.type_desc AS IndexType,
    OBJECT_NAME(i.object_id) AS TableName,
    p.rows AS [RowCount]
FROM sys.indexes i
JOIN sys.partitions p ON i.object_id = p.object_id AND i.index_id = p.index_id
WHERE i.name = 'IX_VectorBench_Vec';
GO

PRINT '=== Done. Record the duration above for comparison. ===';
GO

