/*
    Reset applications 1 and 2 for AI Gateway demo.
    Run this before each Foundry demo pass.
    
    Target: zavafinsqlserver.database.windows.net / zavalending
*/

DELETE FROM dbo.LoanDecisions WHERE ApplicationId IN (1, 2);
UPDATE dbo.LoanApplications SET Status = 'Pending' WHERE ApplicationId IN (1, 2);

SELECT ApplicationId, LoanType, LEFT(LoanPurpose, 80) AS LoanPurpose, Status
FROM dbo.LoanApplications 
WHERE ApplicationId IN (1, 2)
ORDER BY ApplicationId;
GO

PRINT 'Ready — both applications are Pending.'
GO
