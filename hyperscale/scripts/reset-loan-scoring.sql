/*
    Reset Loan Scoring — Clear decisions so applications can be re-scored
    SQL and AI for Developers in Action — Demo 3: "The Engine Knows: Vector Search + AI Scoring"

    Resets one or more loan applications back to 'Pending' status
    so usp_ScoreLoanApplication can be run again for the demo.

    Usage:
      -- Reset Application 1 only:
      .\build\x64\Release\sqlsim.exe -S zavafinsql.database.windows.net -d zavalending -T <token> -i <this-file> -v

      -- Or run inline for a specific ApplicationId:
      -Q "DELETE FROM dbo.LoanDecisions WHERE ApplicationId = 1; UPDATE dbo.LoanApplications SET Status = 'Pending' WHERE ApplicationId = 1;"

    Target: zavafinsql.database.windows.net / zavalending
    Auth:   Access token (-T)
*/

-- ============================================
-- Reset all scored applications back to Pending
-- ============================================
PRINT '=== Resetting loan scoring decisions ==='
GO

-- Show current state before reset
SELECT 
    la.ApplicationId,
    a.FirstName + ' ' + a.LastName AS Applicant,
    la.LoanType,
    la.Status,
    ld.Decision,
    ld.RiskScore,
    ld.RiskCategory
FROM dbo.LoanApplications la
JOIN dbo.Applicants a ON la.ApplicantId = a.ApplicantId
LEFT JOIN dbo.LoanDecisions ld ON la.ApplicationId = ld.ApplicationId
ORDER BY la.ApplicationId;
GO

-- Delete all decisions
DELETE FROM dbo.LoanDecisions;
GO

-- Reset all applications to Pending
UPDATE dbo.LoanApplications 
SET Status = 'Pending';
GO

PRINT '=== Reset complete — all applications are Pending ==='
GO

-- Verify
SELECT 
    la.ApplicationId,
    a.FirstName + ' ' + a.LastName AS Applicant,
    la.LoanType,
    la.Status
FROM dbo.LoanApplications la
JOIN dbo.Applicants a ON la.ApplicantId = a.ApplicantId
ORDER BY la.ApplicationId;
GO
