/*
    Demo 3, Step 5 — Full-Text Search vs Vector Search
    SQL and AI for Developers in Action — Demo 3: "The Engine Knows: Vector Search + AI Scoring"
    
    Remember the prompt from Step 1 that returned ZERO Full-Text results?
    "utterly tapped out and drowning in red ink"
    
    Now we run the exact same prompt through vector search and compare.
    FTS couldn't find a single match — vector search finds 10 relevant loans
    because it understands the MEANING, not just the keywords.
    
    Exports JSON between markers for the runner to extract and save.
    The runner generates 05-fts-vs-vector.html from the JSON.
    
    Target: zavafinsql.database.windows.net / zavalending (Primary)
*/

-- ============================================
-- STEP 5a: Run both searches with the same prompt
-- ============================================
PRINT '=== Comparison: Full-Text Search vs Vector Search ==='
PRINT '    Same prompt from Step 1 — now through the hybrid search procedure.'
GO

DECLARE @prompt NVARCHAR(1000) = N'utterly tapped out and drowning in red ink';

-- ── Full-Text Search (expect 0 rows — same as Step 1) ──
SELECT LoanId
INTO #FTS
FROM dbo.LoanHistory
WHERE FREETEXT(LoanNarrative, @prompt);

-- ── Vector Search via the procedure we built in Step 4 ──
-- usp_HybridLoanSearch generates the embedding and runs VECTOR_SEARCH
CREATE TABLE #VS (
    LoanId BIGINT, LoanType NVARCHAR(30), RequestedAmount DECIMAL(18,2),
    ApprovedAmount DECIMAL(18,2), CreditScore INT, DebtToIncomeRatio DECIMAL(5,2),
    LoanOutcome NVARCHAR(20), DefaultRate DECIMAL(5,4), LoanPurpose NVARCHAR(200),
    ApplicationDate DATE, NarrativePreview NVARCHAR(200), SemanticDistance FLOAT,
    SemanticRelevance NVARCHAR(20)
);
INSERT INTO #VS EXEC dbo.usp_HybridLoanSearch @Prompt = @prompt;
GO

-- ── Display comparison table ──
PRINT ''
PRINT '╔══════════════════════════════════════════════════════════════════════════════════╗'
PRINT '║  COMPARISON: Full-Text Search vs Vector Search                                 ║'
PRINT '║  Prompt: "utterly tapped out and drowning in red ink"                          ║'
PRINT '╚══════════════════════════════════════════════════════════════════════════════════╝'
PRINT ''

SELECT 
    v.LoanId,
    v.LoanType,
    v.CreditScore,
    v.LoanOutcome,
    CASE WHEN f.LoanId IS NOT NULL THEN 'Yes' ELSE '  -' END AS FullText,
    'Yes' AS Vector,
    CASE WHEN f.LoanId IS NOT NULL THEN 'BOTH' ELSE 'Vector Only' END AS FoundBy,
    FORMAT(v.SemanticDistance, 'N4') AS Distance,
    LEFT(v.NarrativePreview, 80) + '...' AS NarrativePreview
INTO #Results
FROM #VS v
LEFT JOIN #FTS f ON v.LoanId = f.LoanId;

SELECT * FROM #Results
ORDER BY Distance, LoanId;
GO

-- ── Summary counts ──
DECLARE @ftsCount INT = (SELECT COUNT(*) FROM #FTS);
DECLARE @vsCount  INT = (SELECT COUNT(*) FROM #VS);
DECLARE @overlap  INT = (SELECT COUNT(*) FROM #FTS f JOIN #VS v ON f.LoanId = v.LoanId);

PRINT ''
PRINT '  ┌─────────────────────────────────────────┐'
PRINT '  │ Full-Text Search found: ' + RIGHT('   ' + CAST(@ftsCount AS VARCHAR), 3) + ' loan(s)    │'
PRINT '  │ Vector Search found:    ' + RIGHT('   ' + CAST(@vsCount AS VARCHAR), 3) + ' loan(s)    │'
PRINT '  │ Overlap (both found):   ' + RIGHT('   ' + CAST(@overlap AS VARCHAR), 3) + ' loan(s)    │'
PRINT '  └─────────────────────────────────────────┘'
PRINT ''
PRINT '  FTS returned 0 rows — none of the words "tapped", "drowning",'
PRINT '  "red", or "ink" appear in any loan narrative.'
PRINT ''
PRINT '  Vector search returned 10 — it understands the MEANING:'
PRINT '  "financially exhausted and losing money".'
PRINT ''
GO

-- ============================================
-- STEP 5b: JSON Export (for HTML viewer)
-- ============================================
DECLARE @ftsCount INT = (SELECT COUNT(*) FROM #FTS);
DECLARE @vsCount  INT = (SELECT COUNT(*) FROM #VS);
DECLARE @overlap  INT = (SELECT COUNT(*) FROM #FTS f JOIN #VS v ON f.LoanId = v.LoanId);

PRINT '---JSON_BEGIN---'
SELECT 
    'Full-Text Search vs Vector Search' AS title,
    'utterly tapped out and drowning in red ink' AS prompt,
    JSON_QUERY((SELECT LoanId, LoanType, CreditScore, LoanOutcome, FullText, Vector, FoundBy, Distance, NarrativePreview FROM #Results ORDER BY Distance, LoanId FOR JSON PATH)) AS results,
    JSON_QUERY((
        SELECT @ftsCount AS FTSCount, @vsCount AS VectorCount, @overlap AS OverlapCount,
               @ftsCount - @overlap AS FTSOnlyCount, @vsCount - @overlap AS VectorOnlyCount,
               (SELECT COUNT(*) FROM #Results) AS DisplayedCount
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
    )) AS summary,
    CONVERT(VARCHAR(30), GETUTCDATE(), 127) AS generatedAt,
    'Demo 3 Step 5 - FTS vs Vector Search' AS source
FOR JSON PATH, WITHOUT_ARRAY_WRAPPER;
PRINT '---JSON_END---'
GO

DROP TABLE #FTS;
DROP TABLE #VS;
DROP TABLE #Results;
GO
