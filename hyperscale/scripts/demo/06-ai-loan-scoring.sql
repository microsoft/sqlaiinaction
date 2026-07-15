-- AI Loan Scoring proc — walk through the code, don't execute
-- The Foundry Agent will call this via SQL MCP Server

CREATE OR ALTER PROCEDURE dbo.usp_ScoreLoanApplication
    @ApplicationId      BIGINT,
    @ModelVersion       NVARCHAR(30) = 'Phi-4'
AS
BEGIN
    SET NOCOUNT ON;
    
    DECLARE @startTime DATETIME2 = SYSUTCDATETIME();
    DECLARE @loanType NVARCHAR(30);
    DECLARE @requestedAmount DECIMAL(18,2);
    DECLARE @applicantIncome DECIMAL(18,2);
    DECLARE @creditScore INT;
    DECLARE @debtToIncomeRatio DECIMAL(5,2);
    DECLARE @loanPurpose NVARCHAR(200);
    DECLARE @applicantName NVARCHAR(200);
    DECLARE @applicantId BIGINT;

    -- 1. Get application details
    SELECT 
        @loanType = la.LoanType,
        @requestedAmount = la.RequestedAmount,
        @loanPurpose = la.LoanPurpose,
        @applicantId = la.ApplicantId,
        @applicantIncome = a.AnnualIncome,
        @creditScore = a.CreditScore,
        @debtToIncomeRatio = a.DebtToIncomeRatio,
        @applicantName = a.FirstName + ' ' + a.LastName
    FROM dbo.LoanApplications la
    JOIN dbo.Applicants a ON la.ApplicantId = a.ApplicantId
    WHERE la.ApplicationId = @ApplicationId;
    
    IF @applicantName IS NULL
    BEGIN
        RAISERROR('Application %I64d not found.', 16, 1, @ApplicationId);
        RETURN;
    END
    
    UPDATE dbo.LoanApplications 
    SET Status = 'Scoring' 
    WHERE ApplicationId = @ApplicationId;

    -- 2. Vector search for similar loans via narrative embeddings
    DECLARE @searchPrompt NVARCHAR(1000) = 
        @loanType + N' loan for $' + FORMAT(@requestedAmount, 'N0') + 
        N', income $' + FORMAT(@applicantIncome, 'N0') + 
        N', credit score ' + CAST(@creditScore AS NVARCHAR(10)) + 
        N', DTI ' + CAST(@debtToIncomeRatio AS NVARCHAR(10)) + 
        N', purpose: ' + ISNULL(@loanPurpose, 'general');
    
    DECLARE @promptEmbedding VECTOR(3072, float16);
    SET @promptEmbedding = AI_GENERATE_EMBEDDINGS(
        @searchPrompt USE MODEL FoundryEmbeddingModel
    );
    
    DECLARE @similarLoans TABLE (
        LoanId BIGINT, LoanType NVARCHAR(30), LoanOutcome NVARCHAR(20),
        RequestedAmount DECIMAL(18,2), ApplicantIncome DECIMAL(18,2),
        CreditScore INT, DebtToIncomeRatio DECIMAL(5,2), DefaultRate DECIMAL(5,4),
        LoanPurpose NVARCHAR(200), NarrativePreview NVARCHAR(200), SemanticDistance FLOAT
    );
    
    INSERT INTO @similarLoans
    SELECT TOP (10) WITH APPROXIMATE
        lh.LoanId, lh.LoanType, lh.LoanOutcome, lh.RequestedAmount,
        lh.ApplicantIncome, lh.CreditScore, lh.DebtToIncomeRatio,
        lh.DefaultRate, lh.LoanPurpose, LEFT(lh.LoanNarrative, 200), vs.distance
    FROM VECTOR_SEARCH(
        TABLE = dbo.LoanNarrativeEmbeddings AS e,
        COLUMN = NarrativeEmbedding,
        SIMILAR_TO = @promptEmbedding,
        METRIC = 'cosine'
    ) AS vs
    JOIN dbo.LoanHistory lh ON e.LoanId = lh.LoanId
    ORDER BY vs.distance;

    -- 3. Aggregate risk metrics from similar loans
    DECLARE @approvalRate DECIMAL(5,2), @avgDefaultRate DECIMAL(5,4);
    DECLARE @similarCount INT, @similarLoanIdJson NVARCHAR(MAX);
    
    SELECT 
        @similarCount = COUNT(*),
        @approvalRate = CAST(SUM(CASE WHEN LoanOutcome IN ('Approved', 'PaidInFull') THEN 1.0 ELSE 0.0 END) 
                        / NULLIF(COUNT(*), 0) * 100 AS DECIMAL(5,2)),
        @avgDefaultRate = AVG(DefaultRate)
    FROM @similarLoans;
    
    SELECT @similarLoanIdJson = '[' + STRING_AGG(CAST(LoanId AS NVARCHAR(20)), ',') + ']'
    FROM @similarLoans;

    -- 4. Build Phi-4 prompt with similar loan context
    DECLARE @similarLoansSummary NVARCHAR(MAX) = '';
    SELECT @similarLoansSummary = @similarLoansSummary + 
        'Loan ' + CAST(LoanId AS NVARCHAR(20)) + ': ' +
        '$' + FORMAT(RequestedAmount, 'N0') + ', Credit ' + CAST(CreditScore AS NVARCHAR(10)) + 
        ', DTI ' + CAST(DebtToIncomeRatio AS NVARCHAR(10)) + 
        ', Outcome: ' + LoanOutcome + CHAR(10)
    FROM @similarLoans ORDER BY SemanticDistance;
    
    DECLARE @prompt NVARCHAR(MAX) = N'You are a loan underwriting AI assistant for ZavaFin. 
Analyze this loan application against similar historical loans and provide a risk assessment.

APPLICATION:
- Loan Type: ' + @loanType + N'
- Requested Amount: $' + FORMAT(@requestedAmount, 'N0') + N'
- Credit Score: ' + CAST(@creditScore AS NVARCHAR(10)) + N'
- DTI: ' + CAST(@debtToIncomeRatio AS NVARCHAR(10)) + N'
- Purpose: ' + ISNULL(@loanPurpose, 'Not specified') + N'

SIMILAR HISTORICAL LOANS (' + CAST(@similarCount AS NVARCHAR(10)) + N' matches via vector similarity):
' + @similarLoansSummary + N'
Respond with JSON: {"risk_score": <0-100>, "risk_category": "<Low|Medium|High|Critical>", "decision": "<Approved|ConditionallyApproved|Denied|ManualReview>", "narrative": "<3-4 sentence assessment>"}';

    -- 5. Call Phi-4 via sp_invoke_external_rest_endpoint
    DECLARE @payload NVARCHAR(MAX) = N'{
        "messages": [
            {"role": "system", "content": "You are a precise loan risk assessment engine. Always respond with valid JSON only."},
            {"role": "user", "content": ' + STRING_ESCAPE(@prompt, 'json') + N'}
        ],
        "max_tokens": 500, "temperature": 0.3
    }';
    SET @payload = REPLACE(@payload, STRING_ESCAPE(@prompt, 'json'), '"' + STRING_ESCAPE(@prompt, 'json') + '"');
    
    DECLARE @response NVARCHAR(MAX), @retval INT;
    EXEC @retval = sp_invoke_external_rest_endpoint
        @url = 'https://zavafin-ai-gateway.azure-api.net/openai/deployments/Phi-4/chat/completions?api-version=2024-08-01-preview',
        @method = 'POST',
        @credential = [https://zavafin-ai-gateway.azure-api.net/],
        @payload = @payload,
        @timeout = 120,
        @response = @response OUTPUT;

    -- 6. Parse AI response
    DECLARE @riskScore DECIMAL(5,2), @riskCategory NVARCHAR(20);
    DECLARE @decision NVARCHAR(30), @narrative NVARCHAR(MAX);
    
    IF @retval = 0
    BEGIN
        DECLARE @content NVARCHAR(MAX);
        SELECT @content = JSON_VALUE(@response, '$.result.choices[0].message.content');
        IF @content LIKE '%```json%'
        BEGIN
            SET @content = SUBSTRING(@content, CHARINDEX('```json', @content) + 7, LEN(@content));
            SET @content = SUBSTRING(@content, 1, CHARINDEX('```', @content) - 1);
        END
        SET @content = LTRIM(RTRIM(@content));
        
        SET @riskScore    = TRY_CAST(JSON_VALUE(@content, '$.risk_score') AS DECIMAL(5,2));
        SET @riskCategory = JSON_VALUE(@content, '$.risk_category');
        SET @decision     = JSON_VALUE(@content, '$.decision');
        SET @narrative    = JSON_VALUE(@content, '$.narrative');
        
        SET @decision = CASE
            WHEN @decision LIKE 'Approve%' THEN 'Approved'
            WHEN @decision LIKE 'Conditional%' THEN 'ConditionallyApproved'
            WHEN @decision LIKE 'Deni%' OR @decision LIKE 'Deny%' OR @decision LIKE 'Reject%' THEN 'Denied'
            WHEN @decision LIKE 'Manual%' OR @decision LIKE 'Review%' THEN 'ManualReview'
            ELSE ISNULL(@decision, 'ManualReview')
        END;
        
        IF @riskScore IS NULL
        BEGIN
            SET @riskScore = 50.0; SET @riskCategory = 'Medium';
            SET @decision = 'ManualReview';
            SET @narrative = 'AI returned response but JSON parsing failed. Raw: ' + LEFT(ISNULL(@content, 'NULL'), 200);
        END
    END
    ELSE
    BEGIN
        SET @riskScore = CASE 
            WHEN @creditScore >= 740 AND @debtToIncomeRatio < 0.30 THEN 25.0
            WHEN @creditScore >= 700 AND @debtToIncomeRatio < 0.36 THEN 45.0
            WHEN @creditScore >= 660 AND @debtToIncomeRatio < 0.43 THEN 65.0
            ELSE 85.0
        END;
        SET @riskCategory = CASE WHEN @riskScore < 30 THEN 'Low' WHEN @riskScore < 60 THEN 'Medium' WHEN @riskScore < 80 THEN 'High' ELSE 'Critical' END;
        SET @decision = CASE WHEN @riskScore < 50 THEN 'Approved' WHEN @riskScore < 70 THEN 'ConditionallyApproved' ELSE 'Denied' END;
        SET @narrative = 'Rule-based fallback: Phi-4 unavailable. Score based on credit (' + CAST(@creditScore AS NVARCHAR) + ') and DTI (' + CAST(@debtToIncomeRatio AS NVARCHAR) + ').';
    END

    -- 7. Store auditable decision with tamper-detection hash
    DECLARE @approvedAmount DECIMAL(18,2) = CASE WHEN @decision IN ('Approved', 'ConditionallyApproved') THEN @requestedAmount ELSE NULL END;
    DECLARE @approvedRate DECIMAL(5,2) = CASE WHEN @decision = 'Approved' THEN 5.49 + (@riskScore / 50.0) WHEN @decision = 'ConditionallyApproved' THEN 6.99 + (@riskScore / 40.0) ELSE NULL END;
    DECLARE @auditInput NVARCHAR(MAX) = CAST(@ApplicationId AS NVARCHAR) + '|' + CAST(@creditScore AS NVARCHAR) + '|' + CAST(@requestedAmount AS NVARCHAR) + '|' + CAST(@riskScore AS NVARCHAR) + '|' + @decision;
    
    DELETE FROM dbo.LoanDecisions WHERE ApplicationId = @ApplicationId AND ApplicantId = @applicantId;
    INSERT INTO dbo.LoanDecisions (
        ApplicationId, ApplicantId, RiskScore, RiskCategory, Decision, ApprovedAmount, ApprovedRate, Narrative,
        SimilarLoanIds, SimilarLoanCount, SimilarApprovalRate, SimilarDefaultRate,
        ModelVersion, ProcessingTimeMs, AuditHash
    ) VALUES (
        @ApplicationId, @applicantId, @riskScore, @riskCategory, @decision, @approvedAmount, @approvedRate, @narrative,
        @similarLoanIdJson, @similarCount, @approvalRate, @avgDefaultRate,
        @ModelVersion, DATEDIFF(MILLISECOND, @startTime, SYSUTCDATETIME()), HASHBYTES('SHA2_256', @auditInput)
    );
    
    UPDATE dbo.LoanApplications SET Status = 'Decided' WHERE ApplicationId = @ApplicationId;

    -- 8. Return result
    SELECT 
        @applicantName AS Applicant, @loanType AS LoanType,
        FORMAT(@requestedAmount, 'C') AS RequestedAmount,
        @riskScore AS RiskScore, @riskCategory AS RiskCategory, @decision AS Decision,
        FORMAT(@approvedAmount, 'C') AS ApprovedAmount, @approvedRate AS InterestRate,
        @narrative AS AIRiskNarrative, @similarCount AS SimilarLoansAnalyzed,
        CAST(@approvalRate AS NVARCHAR) + '%' AS SimilarLoanApprovalRate,
        DATEDIFF(MILLISECOND, @startTime, SYSUTCDATETIME()) AS ProcessingTimeMs;
END
GO
