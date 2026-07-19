# `build/APIM/` — optional AI gateway (off by default)

`usp_ScoreLoanApplication` (build step `04`) calls Phi-4 **directly** by default
(`@UseGateway = 0`). **No APIM is required to run the demo.**

Passing `@UseGateway = 1` routes the same call through an **Azure API Management** AI gateway
for centralized key management, throttling, and optional content-safety filtering. This folder
stands that gateway up and wires the SQL side to it. Full context: the *"APIM — optional AI
gateway"* section of [`../README.md`](../README.md).

> ⚠️ Some of these files contain **live keys/policies** — scrub before publishing.

| File | Purpose |
|------|---------|
| `setup-ai-gateway.ps1` | Stand up the APIM AI gateway in front of the Azure AI endpoint. |
| `apim-config.json` | Gateway configuration (backend, product, subscription). |
| `apim-policy-apikey.xml` / `apim-policy-apikey-nocs.xml` | Subscription/api-key inbound policies (with / without content safety). |
| `add-content-safety.ps1` / `apply-cs-policy.ps1` | Add and apply the content-safety policy. |
| `verify-policy.ps1` | Verify the applied gateway policy. |
| `setup-gateway-demo.sql` | Seed a demo application + create the gateway DB-scoped credential. |
| `10-ai-gateway-switch.sql` | The T-SQL that switches scoring to route through the gateway (`@UseGateway = 1`). |
| [`gateway-rebuild/`](gateway-rebuild/) | Captured APIM config (JSON) + scripts to rebuild the gateway from scratch. |
