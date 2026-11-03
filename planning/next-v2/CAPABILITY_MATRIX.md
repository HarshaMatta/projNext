# Assistant capability evidence

This is a verification register, not a claim of shipping support. Consumer assistants, their model APIs, subscription tiers and enterprise configurations are distinct surfaces. Documentation can identify a candidate path; release claims require a dated live test on the actual target surface.

All entries begin **unverified for Next**. Do not infer support from a similarly named product. NX-003 must confirm the exact Muse product/account and official integration documentation before implementation.

| Provider | Candidate entry point to investigate | Required experiments | Owner task |
|---|---|---|---|
| ChatGPT | Supported app/MCP integration; separate automation/event surface if available | Scoped read; confirmed write; user/account identity; recurring execution; permission persistence; receipt/error reporting | NX-002 |
| Muse | Confirm product and supported connector/tool interface first | Product identity; auth; scoped read/write; schedule support; approval requirements; available context | NX-003 |
| Gemini | Supported connected app/tool integration; distinguish Gemini API function calls from consumer assistant connections | Actual supported surface; tool invocation; write confirmations; recurring execution; context restrictions | NX-004 |
| Apple | App Intents and supported user-invoked/Shortcuts entry points | Intent discovery; explicit inputs; app authentication; offline/retry behavior; trigger availability/permissions on supported OS | NX-004 |

Starting points for source verification: [OpenAI developer documentation](https://developers.openai.com/), [Gemini developer documentation](https://ai.google.dev/gemini-api/docs), [Gemini Help](https://support.google.com/gemini/), [Apple App Intents](https://developer.apple.com/documentation/appintents). Record the exact document URL and retrieval date in each experiment, not only a generic homepage. Muse's official source is intentionally unresolved until product identity is confirmed.

## Required experiment record

For each provider, commit an evidence file containing:

- Date, tester, product name, account tier, region, app/OS version, integration version and test server commit.
- Official source links and what each source establishes.
- Setup/consent steps and granted scopes; no credentials or personal conversation contents.
- Exact supported input context. Distinguish user-supplied context, tool-provided context and unavailable private history.
- Read/create/update/complete outcomes, mutation receipt and resulting task revision.
- Whether approval is required for each operation and whether consent persists on later runs.
- Duplicate/replayed call outcome, stale revision, permission revocation, timeout and provider error behavior.
- Interactive vs scheduled results, actual scheduler owner, timezone behavior and missed-run visibility.
- Conclusion: supported / interactive-only / approval-required / unavailable / unresolved; product implications and next experiment.

## Gate rules

A connector task is not done with a documentation link alone. A scheduling task is not done because an interactive tool call worked. Failed experiments are useful evidence, but unsupported scope must be explicitly removed or re-planned rather than reported as delivered. Do not build around scraping private chats or treating model API credentials as access to a consumer account's history.

At pilot review, publish a concise supported-capabilities table derived from the experiments. Re-test when a provider changes its integration contract or target account/OS configuration changes.
