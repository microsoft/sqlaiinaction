CREATE   PROCEDURE dbo.usp_HybridLoanSearch
    @Prompt             NVARCHAR(1000),     -- Natural language search prompt
    @LoanType           NVARCHAR(30)  = NULL, -- Optional: Auto, Personal, SmallBusiness
    @MinCreditScore     INT           = NULL, -- Optional: minimum credit score filter
    @MaxCreditScore     INT           = NULL, -- Optional: maximum credit score filter
    @LoanOutcome        NVARCHAR(20)  = NULL, -- Optional: Approved, Denied, Default, PaidInFull, Active
    @MinAmount          DECIMAL(18,2) = NULL, -- Optional: minimum requested amount
    @MaxAmount          DECIMAL(18,2) = NULL, -- Optional: maximum requested amount
    @DateFrom           DATE          = NULL, -- Optional: application date range start
    @DateTo             DATE          = NULL, -- Optional: application date range end
    @TopN               INT           = 10    -- Number of results (default 10)
AS
BEGIN
    SET NOCOUNT ON;

    -- Generate the embedding for the user's prompt
    DECLARE @promptEmbedding VECTOR(3072, float16);
    
    SET @promptEmbedding = AI_GENERATE_EMBEDDINGS(
        @Prompt USE MODEL FoundryEmbeddingModel
    );

    -- Hybrid search: VECTOR_SEARCH for ANN similarity + relational filters
    -- VECTOR_SEARCH uses the DiskANN index for approximate nearest neighbor search
    -- WHERE clauses apply traditional business filters (post-filtering)
    SELECT TOP (@TopN) WITH APPROXIMATE
        lh.LoanId,
        lh.LoanType,
        lh.RequestedAmount,
        lh.ApprovedAmount,
        lh.CreditScore,
        lh.DebtToIncomeRatio,
        lh.LoanOutcome,
        lh.DefaultRate,
        lh.LoanPurpose,
        lh.ApplicationDate,
        LEFT(lh.LoanNarrative, 200) AS NarrativePreview,
        vs.distance AS SemanticDistance,
        CASE 
            WHEN vs.distance < 0.15 THEN 'Very High'
            WHEN vs.distance < 0.30 THEN 'High'
            WHEN vs.distance < 0.45 THEN 'Moderate'
            ELSE 'Low'
        END AS SemanticRelevance
    FROM VECTOR_SEARCH(
        TABLE = dbo.LoanNarrativeEmbeddings AS e,
        COLUMN = NarrativeEmbedding,
        SIMILAR_TO = @promptEmbedding,
        METRIC = 'cosine'
    ) AS vs
    JOIN dbo.LoanHistory lh ON e.LoanId = lh.LoanId
    WHERE 1 = 1
      -- Relational filters (applied AFTER vector search — post-filtering)
      AND (@LoanType      IS NULL OR lh.LoanType      = @LoanType)
      AND (@MinCreditScore IS NULL OR lh.CreditScore   >= @MinCreditScore)
      AND (@MaxCreditScore IS NULL OR lh.CreditScore   <= @MaxCreditScore)
      AND (@LoanOutcome    IS NULL OR lh.LoanOutcome   = @LoanOutcome)
      AND (@MinAmount      IS NULL OR lh.RequestedAmount >= @MinAmount)
      AND (@MaxAmount      IS NULL OR lh.RequestedAmount <= @MaxAmount)
      AND (@DateFrom       IS NULL OR lh.ApplicationDate >= @DateFrom)
      AND (@DateTo         IS NULL OR lh.ApplicationDate <= @DateTo)
    ORDER BY vs.distance;
END

GO

