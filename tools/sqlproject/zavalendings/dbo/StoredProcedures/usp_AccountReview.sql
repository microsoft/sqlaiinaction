-- ============================================================
-- 3. usp_AccountReview — Full Account Review (Customer Position)
-- ============================================================
-- TPC-E analog: Customer-Position
-- Steps:
--   1. Read applicant profile
--   2. Read all loan applications + decisions for this applicant
--   3. Aggregate transaction history across applicant's loans
--      (NC index range scans on LoanTransactions)
--   4. Compute account summary statistics
--
-- LastReviewDate UPDATE removed — it took EX page latches on the tiny
-- Applicants table (2-3 pages / 1,000 rows) 265K times per run, blocking
-- SH readers in LoanEligibility (359 threads) and LoanApplication (60 threads).
-- Review timestamps belong in an activity log, not the customer master row.
--
-- CPU profile: MEDIUM (multi-join + aggregation, pure read)
-- ============================================================
CREATE   PROCEDURE dbo.usp_AccountReview
    @ApplicantId INT
AS
SET NOCOUNT ON;
DECLARE @Name NVARCHAR(200), @CreditScore INT, @Income DECIMAL(18,2), @Region NVARCHAR(50);

-- Step 1: Read applicant profile
SELECT @Name = FirstName + ' ' + LastName,
       @CreditScore = CreditScore,
       @Income = AnnualIncome,
       @Region = Region
FROM dbo.Applicants
WHERE ApplicantId = @ApplicantId;

-- Step 2: Read recent applications + decisions (90-day window, matches LoanApplication)
-- Full history is a back-office report; website dashboard shows recent activity only.
-- The date filter keeps row estimates low → stable Nested Loops plan under concurrency.
DECLARE @AppCount INT, @ApprovedCount INT, @TotalRequested DECIMAL(18,2), @TotalApproved DECIMAL(18,2);

SELECT @AppCount = COUNT(*),
       @ApprovedCount = SUM(CASE WHEN d.Decision IN ('Approved', 'ConditionallyApproved') THEN 1 ELSE 0 END),
       @TotalRequested = SUM(a.RequestedAmount),
       @TotalApproved = SUM(ISNULL(d.ApprovedAmount, 0))
FROM dbo.LoanApplications a
LEFT JOIN dbo.LoanDecisions d ON d.ApplicantId = a.ApplicantId AND d.ApplicationId = a.ApplicationId
WHERE a.ApplicantId = @ApplicantId
  AND a.ApplicationDate >= DATEADD(DAY, -90, GETDATE());

-- Step 3: Aggregate transaction history for this applicant's loans
-- Joins LoanHistory to get applicant's loan IDs, then aggregates from LoanTransactions
DECLARE @TotalPaid DECIMAL(18,2), @TotalOutstanding DECIMAL(18,2), @MaxDPD INT, @TxnCount INT;

SELECT @TotalPaid = SUM(CASE WHEN t.TransactionType = 'Payment' THEN t.Amount ELSE 0 END),
       @TotalOutstanding = SUM(CASE WHEN t.TransactionType != 'Payment' THEN t.RunningBalance ELSE 0 END),
       @MaxDPD = MAX(t.DaysPastDue),
       @TxnCount = COUNT(*)
FROM dbo.LoanHistory h
INNER JOIN dbo.LoanTransactions t ON t.LoanId = h.LoanId
WHERE h.ApplicantId = @ApplicantId;

-- Step 4: Read loan history summary
DECLARE @HistCount INT, @HistDefaults INT;

SELECT @HistCount = COUNT(*),
       @HistDefaults = SUM(CASE WHEN LoanOutcome = 'Default' THEN 1 ELSE 0 END)
FROM dbo.LoanHistory
WHERE ApplicantId = @ApplicantId;

GO

