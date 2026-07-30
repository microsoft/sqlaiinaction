-- ============================================================
-- 2. usp_PaymentProcessing — Process a Loan Payment
-- ============================================================
-- TPC-E analog: Trade-Result
-- Steps:
--   1. Read current loan balance (NC index seek on LoanTransactions)
--   2. Read loan terms from LoanHistory (B-tree seek)
--   3. Fraud velocity check — scan recent transactions for suspicious frequency
--      (CCI range scan with date filter + aggregation — CPU-heavy)
--   4. Amortization recalc — compute remaining balance from full payment history
--      (CCI aggregation scan — CPU-heavy)
--   5. Calculate interest/principal split
--   6. INSERT audit row into PaymentProcessingBatch
--
-- Note: LoanTransactions CCI is read-only during OLTP workload.
-- Bulk transactions are consolidated in Phase 8 (nightly batch ETL).
-- This avoids CCI delta store latch contention under high concurrency.
--
-- CPU profile: MEDIUM (CCI scans + aggregations + one write)
-- High concurrency — many threads running this simultaneously
-- ============================================================
CREATE   PROCEDURE dbo.usp_PaymentProcessing
AS
SET NOCOUNT ON;

-- Pick random loan
DECLARE @LoanId BIGINT = (ABS(CHECKSUM(NEWID()) % 50000)) + 1;
DECLARE @Balance DECIMAL(18,2), @DPD INT, @LoanType NVARCHAR(30), @Region NVARCHAR(50);

-- Step 1: Read current balance (NC index seek on IX_LoanTransactions_LoanId)
SELECT TOP 1 @Balance = RunningBalance, @DPD = DaysPastDue,
             @LoanType = LoanType, @Region = Region
FROM dbo.LoanTransactions
WHERE LoanId = @LoanId
ORDER BY TransactionDate DESC;

-- Step 2: Read loan terms from LoanHistory (B-tree seek)
DECLARE @Rate DECIMAL(5,2), @TermMonths INT;
DECLARE @ApplicantId INT;
SELECT TOP 1 @Rate = InterestRate, @TermMonths = TermMonths,
             @ApplicantId = ApplicantId
FROM dbo.LoanHistory
WHERE LoanId = @LoanId;

-- Step 3: Fraud velocity check — count recent transactions for this loan
-- Scans CCI with date filter (segment elimination) + aggregation = CPU work
DECLARE @RecentTxnCount INT, @RecentTxnTotal DECIMAL(18,2), @FraudFlag BIT = 0;
SELECT @RecentTxnCount = COUNT(*),
       @RecentTxnTotal = SUM(Amount)
FROM dbo.LoanTransactions
WHERE LoanId = @LoanId
  AND TransactionDate >= DATEADD(DAY, -30, GETDATE());

-- Flag suspicious velocity (>5 payments in 30 days or >$50K total)
IF @RecentTxnCount > 5 OR ISNULL(@RecentTxnTotal, 0) > 50000
    SET @FraudFlag = 1;

-- Step 4: Amortization recalc — compute actual vs expected balance
-- Full history aggregation across all transactions for this loan (CCI scan + aggregation)
DECLARE @TotalPaid DECIMAL(18,2), @TotalInterest DECIMAL(18,2), @PaymentCount INT;
SELECT @TotalPaid = SUM(CASE WHEN TransactionType = 'Payment' THEN Amount ELSE 0 END),
       @TotalInterest = SUM(CASE WHEN TransactionType = 'Interest' THEN Amount ELSE 0 END),
       @PaymentCount = COUNT(*)
FROM dbo.LoanTransactions
WHERE LoanId = @LoanId;

-- Step 5: Calculate payment components
DECLARE @PayAmt DECIMAL(18,2) = CAST(100 + ABS(CHECKSUM(NEWID()) % 2000) AS DECIMAL(18,2));
DECLARE @IntPart DECIMAL(18,2) = @PayAmt * ISNULL(@Rate, 6.0) / 100.0;
DECLARE @PrinPart DECIMAL(18,2) = @PayAmt - @IntPart;

-- Step 6: INSERT into PaymentProcessingBatch (audit trail for payment)
DECLARE @NewBalance DECIMAL(18,2) = ISNULL(@Balance, 10000) - @PrinPart;

INSERT INTO dbo.PaymentProcessingBatch
    (LoanId, TransactionType, BatchAmount, PrincipalApplied,
     InterestApplied, FeesApplied, NewBalance, AuditTrail)
VALUES
    (@LoanId, 'Payment', @PayAmt, @PrinPart, @IntPart, 0,
     @NewBalance,
     CONCAT('LoanType=', ISNULL(@LoanType, '?'), ' Region=', ISNULL(@Region, '?'),
            ' DPD=', ISNULL(@DPD, 0), ' Rate=', ISNULL(@Rate, 0),
            ' Fraud=', @FraudFlag,
            ' TotalPaid=$', CAST(ISNULL(@TotalPaid, 0) AS INT),
            ' Payments=', ISNULL(@PaymentCount, 0)));

GO

