-- ============================================================
-- 4. usp_RiskExposure — Portfolio Risk Snapshot
-- ============================================================
-- TPC-E analog: Market-Watch
-- Steps:
--   1. Query MonthlyPortfolioSnapshot (12.8K rows, rowstore-sized CCI)
--      for portfolio-wide risk aggregation — lightweight serial scan
--   2. Regional breakdown from same pre-aggregated snapshot
--   3. Cross-reference with LoanHistory credit score distribution
--
-- CPU profile: LIGHT (small table scans — pure read, no writes)
-- Uses pre-aggregated MonthlyPortfolioSnapshot instead of scanning
-- 18M+ row LoanTransactions CCI. Only BranchActivity uses CCI.
-- ============================================================
CREATE   PROCEDURE dbo.usp_RiskExposure
AS
SET NOCOUNT ON;

-- Step 1: Portfolio-wide aggregation from MonthlyPortfolioSnapshot (12.8K rows)
-- Pre-aggregated by Month/LoanType/Region/Channel/CreditScoreBand
DECLARE @TotalOutstanding DECIMAL(18,2), @TotalDefaults INT,
        @AtRiskBalance DECIMAL(18,2), @AvgDPD FLOAT, @ActiveLoans INT;

SELECT @TotalOutstanding = SUM(TotalOutstanding),
       @TotalDefaults = SUM(TotalDefaults),
       @AtRiskBalance = SUM(PortfolioAtRisk),
       @AvgDPD = AVG(AvgDaysPastDue),
       @ActiveLoans = SUM(ActiveLoanCount)
FROM dbo.MonthlyPortfolioSnapshot;

-- Step 2: Regional breakdown from snapshot
DECLARE @RegionCount INT;

SELECT @RegionCount = COUNT(*)
FROM (
    SELECT Region,
           SUM(ActiveLoanCount)   AS Loans,
           SUM(TotalOutstanding)  AS Volume,
           SUM(TotalDefaults)     AS Defaults,
           SUM(PortfolioAtRisk)   AS AtRisk,
           AVG(AvgDaysPastDue)    AS AvgDPD,
           AVG(DefaultRate)       AS DefaultRate
    FROM dbo.MonthlyPortfolioSnapshot
    GROUP BY Region
) sub;

-- Step 3: Credit score distribution from LoanHistory
DECLARE @HistAvgScore INT, @HistCount INT;

SELECT @HistAvgScore = AVG(CreditScore), @HistCount = COUNT(*)
FROM dbo.LoanHistory;

-- Return snapshot (pure read — no write needed for analytics)
SELECT @TotalOutstanding AS TotalOutstanding, @TotalDefaults AS TotalDefaults,
       @ActiveLoans AS ActiveLoans, @RegionCount AS Regions,
       @AtRiskBalance AS AtRiskBalance, @AvgDPD AS AvgDPD,
       @HistAvgScore AS AvgCreditScore, @HistCount AS HistoricalLoans;

GO

