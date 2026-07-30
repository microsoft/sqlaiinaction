CREATE VIEW dbo.vw_AllLoans AS
SELECT 
    LoanId, LoanType, RequestedAmount, ApprovedAmount,
    InterestRate, TermMonths, ApplicantIncome, CreditScore,
    DebtToIncomeRatio, EmploymentYears, LoanPurpose, LoanOutcome,
    DefaultRate, ApplicationDate, DecisionDate
FROM dbo.LoanHistory
UNION ALL
SELECT 
    LoanId, LoanType, RequestedAmount, ApprovedAmount,
    InterestRate, TermMonths, ApplicantIncome, CreditScore,
    DebtToIncomeRatio, EmploymentYears, LoanPurpose, LoanOutcome,
    DefaultRate, ApplicationDate, DecisionDate
FROM dbo.LoanHistoryExpanded;

GO

