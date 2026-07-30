-- ============================================================
-- 5. usp_BranchActivity — Daily Activity Summary
-- ============================================================
-- TPC-E analog: Broker-Volume
-- Steps:
--   1. Scan recent LoanTransactions by channel/region (CCI with
--      date filter — segment elimination on TransactionDate)
--   2. Count recent loan applications by channel
--   3. Compute channel-level summaries
--
-- CPU profile: MEDIUM (filtered CCI scan + rowstore scan — pure read)
-- ============================================================
CREATE   PROCEDURE dbo.usp_BranchActivity
AS
SET NOCOUNT ON;

-- Pick a random recent date window (last 7-60 days) for variety
DECLARE @DaysBack INT = 7 + ABS(CHECKSUM(NEWID()) % 54);
DECLARE @StartDate DATE = DATEADD(DAY, -@DaysBack, GETDATE());

-- Step 1: Scan LoanTransactions for recent window by channel + region
-- Date filter enables segment elimination, but still scans millions of rows
DECLARE @TxnCount INT, @PaymentVol DECIMAL(18,2), @DefaultVol DECIMAL(18,2), @ChannelCount INT;

SELECT @TxnCount = COUNT(*),
       @PaymentVol = SUM(CASE WHEN TransactionType = 'Payment' THEN Amount ELSE 0 END),
       @DefaultVol = SUM(CASE WHEN TransactionType = 'Default' THEN Amount ELSE 0 END),
       @ChannelCount = COUNT(DISTINCT Channel)
FROM dbo.LoanTransactions
WHERE TransactionDate >= @StartDate;

-- Step 2: Channel breakdown for the same window
DECLARE @TopChannel NVARCHAR(20), @TopChannelVol DECIMAL(18,2);

SELECT TOP 1 @TopChannel = Channel, @TopChannelVol = SUM(Amount)
FROM dbo.LoanTransactions
WHERE TransactionDate >= @StartDate
GROUP BY Channel
ORDER BY SUM(Amount) DESC;

-- Step 3: Count recent loan applications
DECLARE @RecentApps INT, @RecentApproved INT;

SELECT @RecentApps = COUNT(*),
       @RecentApproved = SUM(CASE WHEN Status = 'Decided' THEN 1 ELSE 0 END)
FROM dbo.LoanApplications
WHERE ApplicationDate >= @StartDate;

-- Return summary (pure read — report query, no write needed)
SELECT @DaysBack AS DaysBack, @TxnCount AS TransactionCount,
       @PaymentVol AS PaymentVolume, @DefaultVol AS DefaultVolume,
       @TopChannel AS TopChannel, @TopChannelVol AS TopChannelVolume,
       @RecentApps AS RecentApplications, @RecentApproved AS RecentApproved;

GO

