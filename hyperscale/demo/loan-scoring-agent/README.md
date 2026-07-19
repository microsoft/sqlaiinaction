# `demo/loan-scoring-agent/` — use the deployed loan-scoring agent (Part 2)

Part 2 of the demo: the *same* `usp_ScoreLoanApplication` exposed as an MCP tool via **Data
API Builder (DAB)** and driven by a **Microsoft Foundry agent** — "one engine, two surfaces."
This folder is about **using** the agent; the pieces are **deployed** from
[`../../build/loan-scoring-agent/`](../../build/loan-scoring-agent/) (the DAB SQL MCP server on
Container Apps + the Foundry agent).

| File | Purpose |
|------|---------|
| `foundry-agent-setup.md` | Wire the MCP server into a Foundry agent at [ai.azure.com](https://ai.azure.com) and drive it with sample prompts. |
| `test-foundry-agent.ps1` | Exercise the agent programmatically with sample prompts. |

Typical flow once deployed:
1. Add the MCP server as a **Custom → MCP** tool in Foundry (see `foundry-agent-setup.md`).
2. Chat: *"Show me all pending loan applications"* → *"Score loan application #1"* →
   *"What was the decision?"* — the agent calls typed CRUD + the stored procedure (NL2DAB);
   the vector search, Phi-4 call, and audit hash stay in the database.

See [`../README.md`](../README.md) (Part 2) for the full walkthrough.
