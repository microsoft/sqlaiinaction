EXECUTE sp_addextendedproperty @name = N'CONSTITUTION.md', @value = N'
    # Zava Financial — Database Constitution Instructions (Security Policy)
> **Purpose:** These database instructions teach GitHub Copilot Zava Financials security and coding standards.

## Security Standards

- All PII columns (DateOfBirth, Email, PhoneNumber) **must** use Always Encrypted.
- Never use `EXEC(@sql)` or `EXECUTE(@sql)` for dynamic SQL. Always use `sp_executesql` with parameterized queries to prevent SQL injection.
- Never use `SELECT *` in production stored procedures. Always explicitly list column names.
- Application service accounts must follow least-privilege: never grant `db_owner`, `db_ddladmin`, or `sysadmin` to application accounts. Use custom roles with minimal permissions.
- All stored procedures must include `SET NOCOUNT ON` as the first statement.
- Sensitive operations (loan decisions, risk score updates) must be wrapped in explicit transactions with proper error handling (`TRY/CATCH`).

## Coding Standards

- Prefer `EXISTS` over `IN` for subqueries against large tables.
- Always include `WITH (NOLOCK)` on reporting/read-only queries against `LoanHistory` and `AuditLog` tables.
- Index hints are not allowed in production code � use query store or plan guides instead.
- All new stored procedures must include a header comment block with author, date, and description.
- Use schema-qualified object names (e.g., `dbo.Applicants`, not just `Applicants`).

## Naming Conventions

- Stored procedures: `dbo.usp_<Action><Entity>` (e.g., `dbo.usp_GetApplicantLoans`)
- Views: `dbo.vw_<Description>` (e.g., `dbo.vw_ActiveApplicants`)
- Functions: `dbo.fn_<Description>` (e.g., `dbo.fn_CalculateRiskScore`)
- Indexes: `IX_<Table>_<Columns>` (e.g., `IX_LoanHistory_ApplicantId_Date`)

    ';


GO

