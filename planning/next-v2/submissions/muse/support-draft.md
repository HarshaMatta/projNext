# Muse support draft

Exact source: `planning/next-v2/evidence/NX-079.md` at commit [`6262867c0e71a80c5281d765cc4f6215cb772b07`](https://github.com/HarshaMatta/projNext/blob/6262867c0e71a80c5281d765cc4f6215cb772b07/planning/next-v2/evidence/NX-079.md).

> The existing Next custom connector in the Muse macOS app fails during MCP tool discovery with `missing access_token surrogate for credential custom.next`. To reproduce, use the previously registered Next OAuth connector and request one ordinary read-only `tools/list`. At approximately 6:15 p.m. EST on November 26, 2026, Muse reported the error and zero discovered tools.
>
> A prior authorization reportedly completed the token exchange, and the prior pilot reported that the connector had no stored credential for the request. Could you confirm the supported recovery or rebinding flow for a registered custom connector after a successful token exchange, and which sanitized callback or request identifiers would let you correlate the failure?
