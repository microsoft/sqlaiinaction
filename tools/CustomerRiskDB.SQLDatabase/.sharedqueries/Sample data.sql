
-- ============================================
-- SAMPLE DATA — Customers
-- ============================================

INSERT INTO dbo.Customers (FirstName, LastName, Email, PhoneNumber, CustomerSegment, Region)
VALUES
    ('Sarah',   'Chen',       'sarah.chen@contoso.com',     '555-0101', 'Premium',  'US-West'),
    ('Marcus',  'Johnson',    'marcus.j@contoso.com',       '555-0102', 'Standard', 'US-East'),
    ('Priya',   'Patel',      'priya.p@contoso.com',        '555-0103', 'VIP',      'US-West'),
    ('James',   'Wilson',     'james.w@contoso.com',        '555-0104', 'Standard', 'US-Central'),
    ('Elena',   'Rodriguez',  'elena.r@contoso.com',        '555-0105', 'Premium',  'US-East'),
    ('David',   'Kim',        'david.kim@contoso.com',      '555-0106', 'Standard', 'US-West'),
    ('Lisa',    'Thompson',   'lisa.t@contoso.com',          '555-0107', 'VIP',      'EU-West'),
    ('Omar',    'Hassan',     'omar.h@contoso.com',          '555-0108', 'Premium',  'EU-West'),
    ('Maria',   'Santos',     'maria.s@contoso.com',         '555-0109', 'Standard', 'US-East'),
    ('Alex',    'Novak',      'alex.n@contoso.com',          '555-0110', 'Standard', 'US-Central');
GO

-- ============================================
-- SAMPLE DATA — Transactions (last 30 days)
-- ============================================

DECLARE @i INT = 0;
DECLARE @custId INT;
DECLARE @txnType NVARCHAR(30);
DECLARE @amount DECIMAL(18,2);
DECLARE @merchant NVARCHAR(200);
DECLARE @category NVARCHAR(100);
DECLARE @channel NVARCHAR(20);
DECLARE @isIntl BIT;

WHILE @i < 500
BEGIN
    SET @custId = (COALESCE(ABS(CHECKSUM(NEWID())), 0) % 10) + 1;
    SET @txnType = CASE COALESCE(ABS(CHECKSUM(NEWID())), 0) % 5
        WHEN 0 THEN 'Purchase'
        WHEN 1 THEN 'Transfer'
        WHEN 2 THEN 'Withdrawal'
        WHEN 3 THEN 'Deposit'
        WHEN 4 THEN 'Refund'
        ELSE 'Purchase'
    END;
    SET @amount = CAST(COALESCE(ABS(CHECKSUM(NEWID())), 0) % 500000 + 100 AS DECIMAL(18,2)) / 100.0;
    SET @merchant = CASE COALESCE(ABS(CHECKSUM(NEWID())), 0) % 6
        WHEN 0 THEN 'Amazon'
        WHEN 1 THEN 'Costco'
        WHEN 2 THEN 'Shell Gas'
        WHEN 3 THEN 'United Airlines'
        WHEN 4 THEN 'Whole Foods'
        WHEN 5 THEN 'Wire Transfer'
        ELSE 'Amazon'
    END;
    SET @category = CASE COALESCE(ABS(CHECKSUM(NEWID())), 0) % 6
        WHEN 0 THEN 'Retail'
        WHEN 1 THEN 'Grocery'
        WHEN 2 THEN 'Fuel'
        WHEN 3 THEN 'Travel'
        WHEN 4 THEN 'Grocery'
        WHEN 5 THEN 'Transfer'
        ELSE 'Retail'
    END;
    SET @channel = CASE COALESCE(ABS(CHECKSUM(NEWID())), 0) % 4
        WHEN 0 THEN 'Online'
        WHEN 1 THEN 'POS'
        WHEN 2 THEN 'ATM'
        WHEN 3 THEN 'Mobile'
        ELSE 'Online'
    END;
    SET @isIntl = CASE WHEN COALESCE(ABS(CHECKSUM(NEWID())), 1) % 10 = 0 THEN 1 ELSE 0 END;

    INSERT INTO dbo.Transactions (CustomerId, TransactionType, Amount, Currency, MerchantName, MerchantCategory, 
                                   TransactionDate, Location, Channel, IsInternational, Status)
    VALUES (
        @custId, @txnType, @amount, 'USD', @merchant, @category,
        DATEADD(MINUTE, -ABS(CHECKSUM(NEWID())) % 43200, SYSUTCDATETIME()),
        CASE WHEN @isIntl = 1 THEN 'London, UK' ELSE 'Seattle, WA' END,
        @channel, @isIntl, 'Completed'
    );
    SET @i = @i + 1;
END
GO

-- ============================================
-- SAMPLE DATA — Risk Scores
-- ============================================

-- Generate risk scores for a subset of transactions
INSERT INTO dbo.RiskScores (CustomerId, TransactionId, RiskScore, RiskCategory, RiskFactors, ModelVersion, ReviewStatus)
SELECT TOP 150
    t.CustomerId,
    t.TransactionId,
    CASE 
        WHEN t.IsInternational = 1 AND t.Amount > 2000 THEN CAST(75 + (ABS(CHECKSUM(NEWID())) % 25) AS DECIMAL(5,2))
        WHEN t.IsInternational = 1 THEN CAST(50 + (ABS(CHECKSUM(NEWID())) % 30) AS DECIMAL(5,2))
        WHEN t.Amount > 3000 THEN CAST(40 + (ABS(CHECKSUM(NEWID())) % 35) AS DECIMAL(5,2))
        WHEN t.Channel = 'ATM' AND t.Amount > 1000 THEN CAST(30 + (ABS(CHECKSUM(NEWID())) % 30) AS DECIMAL(5,2))
        ELSE CAST(ABS(CHECKSUM(NEWID())) % 30 AS DECIMAL(5,2))
    END,
    CASE 
        WHEN t.IsInternational = 1 AND t.Amount > 2000 THEN 'Critical'
        WHEN t.IsInternational = 1 THEN 'High'
        WHEN t.Amount > 3000 THEN 'Medium'
        ELSE 'Low'
    END,
    CASE 
        WHEN t.IsInternational = 1 THEN '["international_transaction", "amount_threshold"]'
        WHEN t.Amount > 3000 THEN '["high_value_transaction"]'
        WHEN t.Channel = 'ATM' THEN '["atm_withdrawal", "unusual_channel"]'
        ELSE '["routine_transaction"]'
    END,
    'v2.1',
    CASE 
        WHEN t.IsInternational = 1 AND t.Amount > 2000 THEN 'Escalated'
        WHEN t.IsInternational = 1 THEN 'Pending'
        ELSE 'Cleared'
    END
FROM dbo.Transactions t
ORDER BY NEWID();
GO

PRINT 'CustomerRiskDB setup complete. Sample data loaded.';