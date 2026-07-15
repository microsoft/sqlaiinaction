-- Demo 3, Step 7 — Vector Search on Named Replica
-- Connection: zavalending_NamedReplica (read-only)
-- NOTE: Run 07b-cleanup.sql on PRIMARY before this to clean up previous demo runs

-- ** SWITCH TO NAMED REPLICA: zavalending_NamedReplica **

-- Confirm read-only replica
SELECT 
    DATABASEPROPERTYEX(DB_NAME(), 'Updateability') AS ReplicaMode,
    DB_NAME() AS DatabaseName;
GO

-- Signature prompt on the replica
EXEC dbo.usp_HybridLoanSearch 
    @Prompt = N'utterly tapped out and drowning in red ink',
    @TopN = 5;
GO

-- Strong growing business
EXEC dbo.usp_HybridLoanSearch 
    @Prompt = N'highly profitable growing company with excellent credit seeking expansion capital',
    @LoanType = 'SmallBusiness',
    @TopN = 5;
GO

-- Denied overstretched borrowers
EXEC dbo.usp_HybridLoanSearch 
    @Prompt = N'borrower with insufficient income and too much debt for the loan amount requested',
    @LoanOutcome = 'Denied',
    @TopN = 5;
GO
