# Copilot Prompts — Demo 3: "The Engine Knows: Vector Search + AI Scoring"

> **Purpose:** Pre-tested GitHub Copilot chat commands for building and extending the vector search + AI scoring demo live. Use these if incorporating a Copilot-assisted development angle into the demo.

---

## Prompt 1 — Generate the Vector Search Query (for Named Replica)

Use this to have Copilot write the vector similarity search that runs on the Analytics named replica:

```
I have a LoanHistory table with columns: LoanId, LoanType, RequestedAmount, ApplicantIncome, CreditScore, DebtToIncomeRatio, LoanPurpose, LoanOutcome, DefaultRate, ApplicationDate, and ApplicationEmbedding (VECTOR(1536)).

Write a T-SQL query that finds the 10 most similar historical auto loans to a given application embedding. Use VECTOR_DISTANCE with cosine similarity. Filter to loans from 2024 onward with completed outcomes (Approved, PaidInFull, Default, Denied). Show the loan details and similarity distance, ordered by closest match.

This query runs on a Hyperscale NAMED REPLICA (ZavaLendingDB-Analytics, 80 vCores), NOT the primary. Add a comment at the top showing the connection endpoint and a check using DATABASEPROPERTYEX to confirm we're on the read-only replica. Also include a FOR JSON PATH version of the query so the app tier can pass the results to the primary's scoring procedure.
```

**Expected result:** Copilot should generate a query very close to `scripts/01-vector-search-similar-loans.sql` Step 1b, with replica connection context.

---

## Prompt 2 — Build the Scoring Stored Procedure (Primary)

Use this to have Copilot scaffold the AI scoring procedure that runs on the primary:

```
Create a stored procedure dbo.usp_ScoreLoanApplication that runs on the PRIMARY database:
1. Takes @ApplicationId and @SimilarLoansJson parameters
   (@SimilarLoansJson contains vector search results already fetched from the Analytics named replica)
2. Gets the application details from LoanApplications joined with Applicants
3. Parses the similar loans from @SimilarLoansJson using OPENJSON
   (columns: LoanId, LoanOutcome, RequestedAmount, ApplicantIncome, CreditScore, DebtToIncomeRatio, DefaultRate, LoanPurpose, SimilarityDistance)
4. Computes the approval rate and average default rate of the similar loans
5. Calls Azure OpenAI using sp_invoke_external_rest_endpoint to generate a risk narrative
6. Parses the JSON response to get risk_score, risk_category, decision, and narrative
7. Inserts the result into LoanDecisions with full audit trail
8. Returns the decision to the caller

The vector search does NOT run in this procedure — it already ran on the Analytics
named replica and the results were passed in as JSON. This keeps the primary
focused on writes and AI scoring. Use the database-scoped credential 'AzureOpenAI'
for the REST call. Include a fallback if OpenAI is unavailable.
```

**Expected result:** Copilot should generate a procedure similar to `scripts/03-usp-score-loan-application.sql`.

---

## Prompt 2a — Build the Vector Search Procedure (Analytics Replica)

Use this to have Copilot scaffold the vector search procedure that runs on the named replica:

```
Create a stored procedure dbo.usp_FindSimilarLoans that runs on a Hyperscale named replica:
1. Takes @ApplicationId and @TopK parameters, plus @SimilarLoansJson OUTPUT
2. Gets the application embedding and loan type from LoanApplications
3. Runs a VECTOR_DISTANCE search against LoanHistory to find the @TopK most similar loans
   (filtered by loan type, recent 2 years, completed outcomes)
4. Returns the results as a result set (for display)
5. Also packages the results as JSON in @SimilarLoansJson (for passing to the primary)

This runs on the Analytics named replica (ZavaLendingDB-Analytics, 80 vCores).
It's read-only — no writes. The JSON output is what the app tier passes to
usp_ScoreLoanApplication on the primary for AI scoring and decision storage.
```

**Expected result:** Copilot should generate a procedure similar to `scripts/02-usp-find-similar-loans.sql`.

---

## Prompt 3 — Explain the AI Decision

Use this after running the scoring procedure to have Copilot explain what happened:

```
Look at the LoanDecisions table for the most recent decision. Explain what the AI found:
- What similar loans did it compare to?
- What was the approval rate of similar loans?
- Why did it make this decision?
- Is the narrative consistent with the data?

Query the LoanDecisions and LoanHistory tables to verify.
```

---

## Prompt 4 — Add a Compliance Audit View

Use this to extend the schema with Copilot:

```
Create a view dbo.vw_LoanDecisionAudit that joins LoanDecisions with LoanApplications and Applicants. Include:
- Applicant name (anonymized as initials + last 4 of email)
- Loan type and amount
- AI risk score and decision
- The narrative
- Similar loan count and historical approval rate
- Processing time
- Audit hash
- A column that flags decisions where the AI risk score > 70 but the decision was 'Approved' (potential override)

This view will be used by the compliance team on the named replica ZavaLendingDB-Reporting.
```

---

## Prompt 5 — Generate a Dashboard Query for Named Replica

```
Write a T-SQL query for a Power BI dashboard that shows:
- Daily loan decision volume by decision type (Approved, Denied, etc.)
- Average risk score trend over the last 90 days
- Average AI processing time
- Top 5 loan purposes by volume
- Percentage of decisions that went to manual review

This runs on a Hyperscale NAMED REPLICA called ZavaLendingDB-Reporting (40 vCores), 
which has its own connection string and independent compute. All read workloads run 
on named replicas — vector search on the Analytics replica, dashboards on this 
Reporting replica. The primary only handles writes and AI scoring. Optimize for 
read performance.
```
