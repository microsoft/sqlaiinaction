## Demo story and plan

### How easy it can be to get your databases under source control + GitHub Copilot Agent mode and the constitution
Steps
1. have the following windows open: SSMS, schema compare not run, MD preview, add consitution script, github copilot with prompt typed in.
1. Open SSMS
1. Let me kick this off and then I'll show you what we're doing.
1. Create a project from the database, because Bob doesn't let me experiment on production
1. Use GitHub Copilot to add a new stored procedure, note how it references the constitution. 'Create a new stored procedure for scoring loans and make sure it follows our standards'
1. Notice the database has a constitution
1. Don't run it, add it to the project
1. Show schema compare between project and live database

### Let's see how we can take it up a notch
Note, that this is mostly all possible with any SQL, it's just easiest with Fabric SQL since Fabric SQL has source control built in.   

Steps
1. In Fabric portal, brance off of a workspace, just the database we want to work on
1. Show how it's all back by a repo and I check out a branch when I do that
1. Open that database in the MSSQL extension in VSCode
1. Open the schema designer, give GitHub Copilot a prompt to create a new table 'Add a RiskAuditLog table to track when risk scores are reviewed. It should have an auto-incrementing AuditId, a key to RiskScores, an AuditAction column for what happened (like "Reviewed", "Escalated", or "Cleared"), an AuditTimestamp that defaults to the current UTC time, an AuditedBy column, for who performed the action, and a Notes column for free-text comments'
1. Show off the schema designer visually before publishing to the database
1. Mention DAB for the MCP server and copilot integration
1. Return to Fabric and see the pending changes

## Setup

See [Demo setup instructions](setup-instructions.md) for prerequisites and environment preparation.