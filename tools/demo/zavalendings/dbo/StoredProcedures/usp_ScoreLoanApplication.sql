CREATE   PROCEDURE dbo.usp_ScoreLoanApplication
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
    
    -- =========================================
    -- 1. Get the application details
    -- =========================================
    
    SELECT 
        @loanType = la.LoanType,
        @requestedAmount = la.RequestedAmount,
        @loanPurpose = la.LoanPurpose,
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
    
    -- Mark application as being scored
    UPDATE dbo.LoanApplications 
    SET Status = 'Scoring' 
    WHERE ApplicationId = @ApplicationId;
    
    -- =========================================
    -- 2. Find similar loans via narrative embeddings
    --    Uses the LoanNarrativeEmbeddings + DiskANN index
    --    we built in scripts 02-06
    -- =========================================
    
    -- Build a search prompt from the application details
    DECLARE @searchPrompt NVARCHAR(1000) = 
        @loanType + N' loan for $' + FORMAT(@requestedAmount, 'N0') + 
        N', income $' + FORMAT(@applicantIncome, 'N0') + 
        N', credit score ' + CAST(@creditScore AS NVARCHAR(10)) + 
        N', DTI ' + CAST(@debtToIncomeRatio AS NVARCHAR(10)) + 
        N', purpose: ' + ISNULL(@loanPurpose, 'general');
    
    -- Generate embedding for the search prompt
    DECLARE @promptEmbedding VECTOR(3072, float16);
    SET @promptEmbedding = AI_GENERATE_EMBEDDINGS(
        @searchPrompt USE MODEL FoundryEmbeddingModel
    );
    
    -- Find the 10 most similar historical loans using TOP WITH APPROXIMATE
    DECLARE @similarLoans TABLE (
        LoanId              BIGINT,
        LoanType            NVARCHAR(30),
        LoanOutcome         NVARCHAR(20),
        RequestedAmount     DECIMAL(18,2),
        ApplicantIncome     DECIMAL(18,2),
        CreditScore         INT,
        DebtToIncomeRatio   DECIMAL(5,2),
        DefaultRate         DECIMAL(5,4),
        LoanPurpose         NVARCHAR(200),
        NarrativePreview    NVARCHAR(200),
        SemanticDistance    FLOAT
    );
    
    INSERT INTO @similarLoans
    SELECT TOP (10) WITH APPROXIMATE
        lh.LoanId,
        lh.LoanType,
        lh.LoanOutcome,
        lh.RequestedAmount,
        lh.ApplicantIncome,
        lh.CreditScore,
        lh.DebtToIncomeRatio,
        lh.DefaultRate,
        lh.LoanPurpose,
        LEFT(lh.LoanNarrative, 200),
        vs.distance
    FROM VECTOR_SEARCH(
        TABLE = dbo.LoanNarrativeEmbeddings AS e,
        COLUMN = NarrativeEmbedding,
        SIMILAR_TO = @promptEmbedding,
        METRIC = 'cosine'
    ) AS vs
    JOIN dbo.LoanHistory lh ON e.LoanId = lh.LoanId
    ORDER BY vs.distance;
    
    -- =========================================
    -- 3. Compute aggregated risk metrics
    -- =========================================
    
    DECLARE @approvalRate DECIMAL(5,2);
    DECLARE @avgDefaultRate DECIMAL(5,4);
    DECLARE @similarCount INT;
    DECLARE @similarLoanIdJson NVARCHAR(MAX);
    
    SELECT 
        @similarCount = COUNT(*),
        @approvalRate = CAST(SUM(CASE WHEN LoanOutcome IN ('Approved', 'PaidInFull') THEN 1.0 ELSE 0.0 END) 
                        / NULLIF(COUNT(*), 0) * 100 AS DECIMAL(5,2)),
        @avgDefaultRate = AVG(DefaultRate)
    FROM @similarLoans;
    
    SELECT @similarLoanIdJson = '[' + STRING_AGG(CAST(LoanId AS NVARCHAR(20)), ',') + ']'
    FROM @similarLoans;
    
    -- =========================================
    -- 4. Build context for Phi-4
    -- =========================================
    
    DECLARE @similarLoansSummary NVARCHAR(MAX) = '';
    
    SELECT @similarLoansSummary = @similarLoansSummary + 
        'Loan ' + CAST(LoanId AS NVARCHAR(20)) + ': ' +
        '$' + FORMAT(RequestedAmount, 'N0') + ', ' +
        'Income $' + FORMAT(ApplicantIncome, 'N0') + ', ' +
        'Credit ' + CAST(CreditScore AS NVARCHAR(10)) + ', ' +
        'DTI ' + CAST(DebtToIncomeRatio AS NVARCHAR(10)) + ', ' +
        'Purpose: ' + ISNULL(LoanPurpose, 'N/A') + ', ' +
        'Outcome: ' + LoanOutcome + 
        CASE WHEN DefaultRate IS NOT NULL THEN ', Default Risk: ' + CAST(DefaultRate AS NVARCHAR(10)) ELSE '' END +
        CHAR(10)
    FROM @similarLoans
    ORDER BY SemanticDistance;
    
    DECLARE @prompt NVARCHAR(MAX) = N'You are a loan underwriting AI assistant for ZavaFin. 
Analyze this loan application against similar historical loans and provide a risk assessment.

APPLICATION:
- Loan Type: ' + @loanType + N'
- Requested Amount: $' + FORMAT(@requestedAmount, 'N0') + N'
- Applicant Income: $' + FORMAT(@applicantIncome, 'N0') + N'
- Credit Score: ' + CAST(@creditScore AS NVARCHAR(10)) + N'
- Debt-to-Income Ratio: ' + CAST(@debtToIncomeRatio AS NVARCHAR(10)) + N'
- Purpose: ' + ISNULL(@loanPurpose, 'Not specified') + N'

SIMILAR HISTORICAL LOANS (' + CAST(@similarCount AS NVARCHAR(10)) + N' matches, found via vector similarity on loan narratives):
' + @similarLoansSummary + N'

AGGREGATE METRICS:
- Approval rate among similar loans: ' + CAST(@approvalRate AS NVARCHAR(10)) + N'%
- Average default rate: ' + CAST(ISNULL(@avgDefaultRate, 0) AS NVARCHAR(10)) + N'

Provide a concise risk narrative (3-4 sentences) that:
1. References the applicant''s stated loan purpose and business type
2. References the similar loan patterns found
3. Identifies the key risk factors
4. States a clear recommendation (Approve, Conditionally Approve, Deny, or Manual Review)
5. Is written for a human underwriter to review

Respond with ONLY a JSON object: {"risk_score": <0-100>, "risk_category": "<Low|Medium|High|Critical>", "decision": "<Approved|ConditionallyApproved|Denied|ManualReview>", "narrative": "<your narrative>"}';
    
    -- =========================================
    -- 5. Call Phi-4 via sp_invoke_external_rest_endpoint
    --    Uses the same Azure AI Services credential as embeddings
    -- =========================================
    
    DECLARE @payload NVARCHAR(MAX) = N'{
        "messages": [
            {"role": "system", "content": "You are a precise loan risk assessment engine. Always respond with valid JSON only."},
            {"role": "user", "content": ' + STRING_ESCAPE(@prompt, 'json') + N'}
        ],
        "max_tokens": 500,
        "temperature": 0.3
    }';

    -- Fix: properly quote the escaped prompt in JSON
    SET @payload = REPLACE(@payload, STRING_ESCAPE(@prompt, 'json'), '"' + STRING_ESCAPE(@prompt, 'json') + '"');
    
    DECLARE @response NVARCHAR(MAX);
    DECLARE @retval INT;
    
    EXEC @retval = sp_invoke_external_rest_endpoint
        @url = 'https://zavafinai.cognitiveservices.azure.com/openai/deployments/Phi-4/chat/completions?api-version=2024-08-01-preview',
        @method = 'POST',
        @credential = [https://zavafinai.cognitiveservices.azure.com/],
        @payload = @payload,
        @timeout = 120,
        @response = @response OUTPUT;
    
    -- =========================================
    -- 6. Parse the AI response
    -- =========================================
    
    DECLARE @riskScore DECIMAL(5,2);
    DECLARE @riskCategory NVARCHAR(20);
    DECLARE @decision NVARCHAR(30);
    DECLARE @narrative NVARCHAR(MAX);
    
    IF @retval = 0
    BEGIN
        DECLARE @content NVARCHAR(MAX);
        SELECT @content = JSON_VALUE(@response, '$.result.choices[0].message.content');
        
        -- Strip markdown code fences if present (some models wrap JSON in ```json...```)
        IF @content LIKE '%```json%'
        BEGIN
            SET @content = SUBSTRING(@content, CHARINDEX('```json', @content) + 7, LEN(@content));
            SET @content = SUBSTRING(@content, 1, CHARINDEX('```', @content) - 1);
        END
        SET @content = LTRIM(RTRIM(@content));
        
        -- Parse the structured response
        SET @riskScore    = TRY_CAST(JSON_VALUE(@content, '$.risk_score') AS DECIMAL(5,2));
        SET @riskCategory = JSON_VALUE(@content, '$.risk_category');
        SET @decision     = JSON_VALUE(@content, '$.decision');
        SET @narrative    = JSON_VALUE(@content, '$.narrative');
        
        -- Normalize decision variants (LLMs may return "Approve" instead of "Approved", etc.)
        SET @decision = CASE
            WHEN @decision LIKE 'Approve%' THEN 'Approved'
            WHEN @decision LIKE 'Conditional%' THEN 'ConditionallyApproved'
            WHEN @decision LIKE 'Deni%' OR @decision LIKE 'Deny%' OR @decision LIKE 'Reject%' THEN 'Denied'
            WHEN @decision LIKE 'Manual%' OR @decision LIKE 'Review%' THEN 'ManualReview'
            ELSE ISNULL(@decision, 'ManualReview')
        END;
        
        -- Fallback if JSON parsing fails
        IF @riskScore IS NULL
        BEGIN
            SET @riskScore = 50.0;
            SET @riskCategory = 'Medium';
            SET @decision = 'ManualReview';
            SET @narrative = 'AI returned response but JSON parsing failed. Raw: ' + LEFT(ISNULL(@content, 'NULL'), 200);
        END
    END
    ELSE
    BEGIN
        -- Fallback: rule-based scoring if Phi-4 call fails
        SET @riskScore = CASE 
            WHEN @creditScore >= 740 AND @debtToIncomeRatio < 0.30 THEN 25.0
            WHEN @creditScore >= 700 AND @debtToIncomeRatio < 0.36 THEN 45.0
            WHEN @creditScore >= 660 AND @debtToIncomeRatio < 0.43 THEN 65.0
            ELSE 85.0
        END;
        SET @riskCategory = CASE 
            WHEN @riskScore < 30 THEN 'Low'
            WHEN @riskScore < 60 THEN 'Medium'
            WHEN @riskScore < 80 THEN 'High'
            ELSE 'Critical'
        END;
        SET @decision = CASE 
            WHEN @riskScore < 50 THEN 'Approved'
            WHEN @riskScore < 70 THEN 'ConditionallyApproved'
            ELSE 'Denied'
        END;
        SET @narrative = 'Rule-based fallback: Phi-4 endpoint unavailable. Score based on credit score (' 
            + CAST(@creditScore AS NVARCHAR) + ') and DTI ratio (' 
            + CAST(@debtToIncomeRatio AS NVARCHAR) + '). Response: '
            + LEFT(ISNULL(@response, 'NULL'), 200);
    END
    
    -- =========================================
    -- 7. Store the decision (auditable, explainable)
    -- =========================================
    
    DECLARE @approvedAmount DECIMAL(18,2) = CASE 
        WHEN @decision IN ('Approved', 'ConditionallyApproved') THEN @requestedAmount
        ELSE NULL
    END;
    
    DECLARE @approvedRate DECIMAL(5,2) = CASE
        WHEN @decision = 'Approved' THEN 5.49 + (@riskScore / 50.0)
        WHEN @decision = 'ConditionallyApproved' THEN 6.99 + (@riskScore / 40.0)
        ELSE NULL
    END;
    
    -- Compute audit hash for tamper detection
    DECLARE @auditInput NVARCHAR(MAX) = CAST(@ApplicationId AS NVARCHAR) + '|' +
        CAST(@creditScore AS NVARCHAR) + '|' + CAST(@requestedAmount AS NVARCHAR) + '|' +
        CAST(@riskScore AS NVARCHAR) + '|' + @decision;
    
    -- Clean up any previous scoring for this application (re-runnable)
    DELETE FROM dbo.LoanDecisions WHERE ApplicationId = @ApplicationId;
    
    INSERT INTO dbo.LoanDecisions (
        ApplicationId, RiskScore, RiskCategory, Decision,
        ApprovedAmount, ApprovedRate, Narrative,
        SimilarLoanIds, SimilarLoanCount, SimilarApprovalRate, SimilarDefaultRate,
        ModelVersion, ProcessingTimeMs, AuditHash
    )
    VALUES (
        @ApplicationId, @riskScore, @riskCategory, @decision,
        @approvedAmount, @approvedRate, @narrative,
        @similarLoanIdJson, @similarCount, @approvalRate, @avgDefaultRate,
        @ModelVersion, DATEDIFF(MILLISECOND, @startTime, SYSUTCDATETIME()),
        HASHBYTES('SHA2_256', @auditInput)
    );
    
    -- Mark application as decided
    UPDATE dbo.LoanApplications 
    SET Status = 'Decided' 
    WHERE ApplicationId = @ApplicationId;
    
    -- =========================================
    -- 8. Return the result (for the demo audience)
    -- =========================================
    
    SELECT 
        @applicantName                  AS Applicant,
        @loanType                       AS LoanType,
        FORMAT(@requestedAmount, 'C')   AS RequestedAmount,
        @riskScore                      AS RiskScore,
        @riskCategory                   AS RiskCategory,
        @decision                       AS Decision,
        FORMAT(@approvedAmount, 'C')    AS ApprovedAmount,
        @approvedRate                   AS InterestRate,
        @narrative                      AS AIRiskNarrative,
        @similarCount                   AS SimilarLoansAnalyzed,
        CAST(@approvalRate AS NVARCHAR) + '%' AS SimilarLoanApprovalRate,
        @avgDefaultRate                 AS SimilarLoanAvgDefaultRate,
        DATEDIFF(MILLISECOND, @startTime, SYSUTCDATETIME()) AS ProcessingTimeMs;
END

GO

