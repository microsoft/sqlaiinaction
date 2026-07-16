-- Demo 3, Step 6 — Legacy vs WITH APPROXIMATE
-- Old way: find 5 nearest vectors, THEN filter → rows lost
-- New way: filter DURING DiskANN traversal → 5 qualifying rows

-- OLD: CTE post-filtering — loses rows
EXEC dbo.usp_HybridLoanSearchLegacy
    @Prompt = N'utterly tapped out and drowning in red ink',
    @LoanType = 'SmallBusiness',
    @MinCreditScore = 700,
    @TopN = 5;
GO

-- NEW: WITH APPROXIMATE — filters during search
EXEC dbo.usp_HybridLoanSearch
    @Prompt = N'utterly tapped out and drowning in red ink',
    @LoanType = 'SmallBusiness',
    @MinCreditScore = 700,
    @TopN = 5;
GO
