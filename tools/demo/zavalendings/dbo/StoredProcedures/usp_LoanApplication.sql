-- ============================================================
-- 1. usp_LoanApplication — Submit a Loan Application
-- ============================================================
-- TPC-E analog: Trade-Order
-- Steps:
--   1. Read applicant profile (B-tree seek, 1 row)
--   2. Duplicate application check — count recent apps for same applicant
--      (clustered index range scan + aggregation — CPU work)
--   3. Income verification — aggregate payment history across applicant's
--      existing loans (multi-table join + CCI aggregation — CPU-heavy)
--   4. Look up LoanRiskSummary (16 rows, PK seek) for pre-aggregated risk metrics
--   5. Compute risk score from aggregated metrics + verification results
--   6. INSERT new LoanApplication (single auto-commit — no explicit txn needed)
--
-- Note: LoanDecision is a separate internal process that runs after AI scoring.
-- The decision proc would be called asynchronously after reviewing scoring results.
--
-- CPU profile: MEDIUM (CCI scan + joins + aggregation + 1 write)
-- ============================================================
CREATE   PROCEDURE dbo.usp_LoanApplication
    @ApplicantId INT
AS
SET NOCOUNT ON;
DECLARE @CreditScore INT, @Income DECIMAL(18,2), @DTI DECIMAL(5,2), @Region NVARCHAR(50);

-- Step 1: Read applicant profile (index seek)
SELECT @CreditScore = CreditScore, @Income = AnnualIncome,
       @DTI = DebtToIncomeRatio, @Region = Region
FROM dbo.Applicants
WHERE ApplicantId = @ApplicantId;

-- Step 2: Duplicate application check — count recent apps for this applicant
-- Scans LoanApplications CI range (CPU work)
DECLARE @RecentAppCount INT;
SELECT @RecentAppCount = COUNT(*)
FROM dbo.LoanApplications
WHERE ApplicantId = @ApplicantId
  AND ApplicationDate >= DATEADD(DAY, -90, GETDATE());

-- Step 3: Income verification — aggregate payment history across borrower's loans
-- Multi-table join: LoanHistory → LoanTransactions CCI aggregation (CPU-heavy)
DECLARE @TotalPaid DECIMAL(18,2), @TotalOutstanding DECIMAL(18,2),
        @MaxDPD INT, @LoanCount INT;
SELECT @TotalPaid = SUM(CASE WHEN t.TransactionType = 'Payment' THEN t.Amount ELSE 0 END),
       @TotalOutstanding = SUM(t.RunningBalance),
       @MaxDPD = MAX(t.DaysPastDue),
       @LoanCount = COUNT(DISTINCT h.LoanId)
FROM dbo.LoanHistory h
INNER JOIN dbo.LoanTransactions t ON t.LoanId = h.LoanId
WHERE h.ApplicantId = @ApplicantId;

-- Determine credit band for score range lookup
DECLARE @Band NVARCHAR(20) = CASE
    WHEN @CreditScore >= 750 THEN 'Excellent'
    WHEN @CreditScore >= 700 THEN 'Good'
    WHEN @CreditScore >= 650 THEN 'Fair'
    ELSE 'Poor'
END;

-- Random loan parameters (use CASE not CHOOSE — CHOOSE can return NULL under concurrency)
DECLARE @rndType INT = ABS(CHECKSUM(NEWID()) % 4);
DECLARE @LoanType NVARCHAR(30) = CASE @rndType
    WHEN 0 THEN 'Auto' WHEN 1 THEN 'Personal'
    WHEN 2 THEN 'SmallBusiness' ELSE 'HomeImprovement' END;
DECLARE @Amount DECIMAL(18,2) = CAST(5000 + ABS(CHECKSUM(NEWID()) % 195000) AS DECIMAL(18,2));
DECLARE @rndTerm INT = ABS(CHECKSUM(NEWID()) % 5);
DECLARE @Term INT = CASE @rndTerm
    WHEN 0 THEN 12 WHEN 1 THEN 24 WHEN 2 THEN 36
    WHEN 3 THEN 48 ELSE 60 END;

-- Step 4: Look up pre-aggregated risk metrics from LoanRiskSummary
-- (16 rows, PK seek by LoanType + CreditBand — zero parallelism, zero contention)
DECLARE @SimDefaultRate DECIMAL(5,4), @SimCount INT, @AvgDPD FLOAT, @AtRiskBal DECIMAL(18,2);

SELECT @SimDefaultRate = AvgDefaultRate,
       @SimCount = LoanCount,
       @AvgDPD = AvgDaysPastDue,
       @AtRiskBal = AtRiskBalance
FROM dbo.LoanRiskSummary
WHERE LoanType = @LoanType
  AND CreditBand = @Band;

-- Step 5: Compute risk score (blended from credit score + verification results)
-- Factor in existing loan exposure and recent application velocity
DECLARE @ExposureFactor DECIMAL(5,2) = CASE
    WHEN ISNULL(@TotalOutstanding, 0) > 500000 THEN 15.0
    WHEN ISNULL(@TotalOutstanding, 0) > 200000 THEN 10.0
    WHEN ISNULL(@TotalOutstanding, 0) > 100000 THEN 5.0
    ELSE 0.0 END;
DECLARE @VelocityFactor DECIMAL(5,2) = CASE
    WHEN ISNULL(@RecentAppCount, 0) > 5 THEN 20.0
    WHEN ISNULL(@RecentAppCount, 0) > 3 THEN 10.0
    ELSE 0.0 END;

DECLARE @Risk DECIMAL(5,2) = CAST(
    CASE WHEN @CreditScore >= 750 THEN 10 + ABS(CHECKSUM(NEWID()) % 20)
         WHEN @CreditScore >= 700 THEN 30 + ABS(CHECKSUM(NEWID()) % 25)
         WHEN @CreditScore >= 650 THEN 55 + ABS(CHECKSUM(NEWID()) % 20)
         ELSE 75 + ABS(CHECKSUM(NEWID()) % 25)
    END AS DECIMAL(5,2));
-- Cap at 99 after adding exposure/velocity factors
SET @Risk = CASE WHEN @Risk + @ExposureFactor + @VelocityFactor > 99 THEN 99
                 ELSE @Risk + @ExposureFactor + @VelocityFactor END;

-- Step 6: INSERT new loan application (auto-commit, no explicit txn needed)
DECLARE @rndCh INT = ABS(CHECKSUM(NEWID()) % 4);
DECLARE @Channel NVARCHAR(20) = CASE @rndCh
    WHEN 0 THEN 'Web' WHEN 1 THEN 'Mobile'
    WHEN 2 THEN 'Branch' ELSE 'PartnerAPI' END;

INSERT INTO dbo.LoanApplications
    (ApplicantId, LoanType, RequestedAmount, TermMonths, LoanPurpose, Channel, Status)
VALUES
    (@ApplicantId, @LoanType, @Amount, @Term, 'Scale workload test',
     @Channel, 'Submitted');

-- Note: LoanTransactions CCI is read-only during OLTP workload.
-- Bulk transactions are consolidated in Phase 8 (nightly batch ETL).
-- This avoids CCI delta store latch contention under high concurrency.

GO

