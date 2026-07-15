/*
    Demo 3, Step 1 — Full-Text Search: The Limitation
    SQL and AI for Developers in Action — Demo 3: "The Engine Knows: Vector Search + AI Scoring"
    
    Show that Full-Text Search on LoanNarrative CANNOT handle natural-
    language prompts. FTS requires exact keywords — when none of the 
    prompt words appear in the data, it returns zero rows.
    
    The exact same prompt is reused in Step 5, where vector search 
    finds 10 semantically relevant loans. That contrast is the point.
    
    Target: zavafinsql.database.windows.net / zavalending
    Auth:   Access token (-T)
    
    Run with sqlsim:
      .\build\x64\Release\sqlsim.exe -S zavafinsql.database.windows.net -d zavalending -T <token> -i <this-file> -v
*/

-- ============================================
-- STEP 1a: FTS works for exact keywords
-- ============================================
PRINT '=== Full-Text Search: Keyword search (this works) ==='
GO

-- "Let's start with what SQL Server has always been great at — Full-Text Search."
-- "I want to find loans related to electric vehicles."

SELECT LoanId, LoanType, LoanPurpose, LoanOutcome,
       LEFT(LoanNarrative, 100) + '...' AS NarrativePreview
FROM dbo.LoanHistory
WHERE CONTAINS(LoanNarrative, 'electric');
GO

-- "That works. CONTAINS finds the word 'electric'. Classic keyword search."

-- ============================================
-- STEP 1b: FTS fails with everyday language
-- ============================================
PRINT '=== Full-Text Search: Everyday language prompt (zero results) ==='
GO

-- "But what if a loan officer asks a question the way they actually think?"
-- "None of these words appear in our loan narratives — FTS finds nothing."

DECLARE @prompt NVARCHAR(1000) = N'utterly tapped out and drowning in red ink';

PRINT '  Prompt: "utterly tapped out and drowning in red ink"'
PRINT ''

SELECT LoanId, LoanType, LoanPurpose, LoanOutcome,
       LEFT(LoanNarrative, 100) + '...' AS NarrativePreview
FROM dbo.LoanHistory
WHERE FREETEXT(LoanNarrative, @prompt);
GO

-- "Zero rows. FREETEXT searches for WORDS — 'tapped', 'drowning', 
--  'red', 'ink'. None of those words appear in any loan narrative.
--  But the MEANING is clear: financially exhausted and losing money.
--
--  We need the engine to understand meaning, not just match keywords.
--  That's exactly what vector search does. Let me show you."

PRINT '=== Full-Text Search cannot bridge the semantic gap. Time for vectors. ==='
GO
