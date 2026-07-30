-- ============================================================
-- 6. usp_LoanEligibility — Eligibility Check (Pure Read)
-- ============================================================
-- TPC-E analog: Trade-Lookup
-- The most common operation on a lending website — visitors check
-- "do I qualify?" without submitting an application.
-- Steps:
--   1. Read applicant profile (B-tree seek)
--   2. Count existing loans + total outstanding (LoanHistory seek)
--   3. Compute DTI ratio, estimated payment, risk tier (CPU math)
--
-- Application velocity check ("applied too many times") is a fraud/abuse
-- control that belongs in usp_LoanApplication at submission time, not here.
--
-- CPU profile: LIGHT per-call but HIGH at volume (pure CPU, zero writes)
-- No INSERT, no LoanApplications access — zero latch pressure. More vCores directly helps.
-- ============================================================
CREATE   PROCEDURE dbo.usp_LoanEligibility
    @ApplicantId INT
AS
SET NOCOUNT ON;
DECLARE @CreditScore INT, @Income DECIMAL(18,2), @DTI DECIMAL(5,2), @Region NVARCHAR(50);

-- Step 1: Read applicant profile (index seek)
SELECT @CreditScore = CreditScore, @Income = AnnualIncome,
       @DTI = DebtToIncomeRatio, @Region = Region
FROM dbo.Applicants
WHERE ApplicantId = @ApplicantId;

-- Step 2: Existing loan exposure (LoanHistory seek + aggregation)
DECLARE @ExistingLoans INT, @TotalOutstanding DECIMAL(18,2), @AvgRate DECIMAL(5,2);
SELECT @ExistingLoans = COUNT(*),
       @TotalOutstanding = SUM(ApprovedAmount),
       @AvgRate = AVG(InterestRate)
FROM dbo.LoanHistory
WHERE ApplicantId = @ApplicantId;

-- Step 3: Compute eligibility (pure CPU math — no writes)
DECLARE @RequestedAmount DECIMAL(18,2) = CAST(5000 + ABS(CHECKSUM(NEWID()) % 95000) AS DECIMAL(18,2));
DECLARE @EstMonthlyPayment DECIMAL(18,2) = @RequestedAmount * (ISNULL(@AvgRate, 6.0) / 100.0 / 12.0) /
    (1.0 - POWER(1.0 + (ISNULL(@AvgRate, 6.0) / 100.0 / 12.0), -60));
DECLARE @NewDTI DECIMAL(5,2) = CASE WHEN ISNULL(@Income, 50000) > 0
    THEN (ISNULL(@DTI, 30) * ISNULL(@Income, 50000) / 100.0 + @EstMonthlyPayment * 12) / ISNULL(@Income, 50000) * 100.0
    ELSE 99.0 END;
DECLARE @RiskTier NVARCHAR(20) = CASE
    WHEN ISNULL(@CreditScore, 650) >= 750 AND @NewDTI < 36 THEN 'Excellent'
    WHEN ISNULL(@CreditScore, 650) >= 700 AND @NewDTI < 43 THEN 'Good'
    WHEN ISNULL(@CreditScore, 650) >= 650 AND @NewDTI < 50 THEN 'Fair'
    ELSE 'Poor' END;
DECLARE @Eligible BIT = CASE
    WHEN @NewDTI < 50 AND ISNULL(@CreditScore, 650) >= 620 THEN 1
    ELSE 0 END;

-- Return result (SELECT — no write, CPU only)
SELECT @ApplicantId AS ApplicantId, @CreditScore AS CreditScore,
       @Income AS Income, @ExistingLoans AS ExistingLoans,
       @TotalOutstanding AS TotalOutstanding, @RequestedAmount AS RequestedAmount,
       @EstMonthlyPayment AS EstMonthlyPayment, @NewDTI AS NewDTI,
       @RiskTier AS RiskTier, @Eligible AS Eligible;

GO

