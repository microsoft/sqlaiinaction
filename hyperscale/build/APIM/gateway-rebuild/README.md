# `gateway-rebuild/` — rebuild the APIM gateway from captured config

A snapshot of the APIM AI gateway exported to JSON, plus scripts to **recreate it from
scratch** (or diff/verify a running instance). Use this when the gateway was torn down or you
want to stand up an identical one elsewhere. This is a sub-utility of the optional
[`../`](../) AI gateway — not needed to run the demo.

> ⚠️ Contains **live keys/named values/subscription keys** — scrub before publishing.

**Scripts**
| File | Purpose |
|------|---------|
| `capture-gateway.ps1` | Export a running APIM instance's config to the JSON files here. |
| `rebuild-config.ps1` | Recreate the APIM service + APIs/backends/products/subscriptions from the JSON. |
| `apply-apikey-policy.ps1` | Apply the api-key inbound policy to the rebuilt API. |
| `test-gateway-loop.ps1` | Smoke-test the gateway endpoint in a loop. |

**Captured config (JSON)** — `service.json`, `apis.json`, `api-operations.json`,
`backends.json`, `products.json`, `subscriptions.json`, `subscription-keys.json`,
`namedvalues.json`, `mi-role-assignments.json`.

**Policies (XML)** — `global-policy.xml`, `api-policy.xml`, `apikey-api-policy.xml`,
`original-api-policy.xml`.
