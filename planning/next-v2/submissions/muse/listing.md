# Next — Muse Connector Platform package

## Overview fields entered in the portal

- Connector name: Next
- Company or developer: Harsha Matta, pending publisher confirmation
- Website: https://harshamatta.github.io/projNext/
- Example prompts: Show my open tasks in the Next Inbox. Add Schedule a bike tune-up to my Next Inbox. Rename the bike tune-up task to Book a spring bike tune-up.
- Payments: the connector does not accept payments.
- Support: https://harshamatta.github.io/projNext/connect/support/
- Privacy: https://harshamatta.github.io/projNext/connect/privacy/
- Terms: https://harshamatta.github.io/projNext/connect/terms/
- Connector icon: included `Next-512.png`
- Publisher fields required before the technical form opens: name matching government ID and company work email.

The draft uses the candidate URLs while the site pages are prepared. The form is open at [Muse Connector Platform](https://platform.muse.ai/submission).

## Technical integration packet

Verified from source, not a fresh hosted request. Transport/schema source: `supabase/functions/_shared/mcp.ts`, `mcp_http.ts`, `mcp_tools.ts`, `oauth_consent.ts`; configuration source: `connectors/muse/README.md`. These details describe the custom pilot until reviewed-directory setup is verified.

| Item | Existing custom pilot value |
| --- | --- |
| MCP endpoint | `https://qccanuremdtywpaelcwm.supabase.co/functions/v1/v2/mcp` |
| Protected resource metadata | `https://qccanuremdtywpaelcwm.supabase.co/functions/v1/v2/.well-known/oauth-protected-resource` |
| Transport | Authenticated stateless JSON-RPC 2.0 POST; Streamable HTTP JSON responses; no GET/SSE/session mode |
| Supported protocol strings in code | `2025-03-26`, `2025-06-18`, `2025-11-25`; default `2025-06-18` |
| OAuth | Authorization code with S256 PKCE; exact resource audience and live application grant; unrestricted DCR disabled |
| Existing public client ID | `dad3229c-e1d0-4307-8a39-f1ad0356de52` |
| Existing client auth | Public client, no secret, `token_endpoint_auth_method: none` according to pilot README |
| Existing registered callback | `https://agent.meta.ai/api/hatch/oauth/callback` according to pilot README; not verified as the directory callback |
| Application grant | Exactly `read` + `routine_write`, Inbox true, no project IDs in current Muse consent; these are Next capabilities, not invented provider OAuth scopes |
| Browser setup/consent | `https://harshamatta.github.io/projNext/connect/consent.html`; same Apple identity as native Next |
| Environment label | Existing hosted custom pilot; production/submitted environment decision pending |

Copy actual OAuth issuer/auth/token URLs and provider scopes from current discovery/portal into final setup; do not derive them by guesswork. If directory intake supplies a different client/callback, review and bind it explicitly before tool acceptance. Never send owner/admin credentials, Apple signing material, access tokens or refresh tokens in chat, this packet or normal email.

## Submitted tool documentation

For Muse, `handleMcpJsonRpc` selects the restricted four-tool array when `connectionProvider` is `muse` (also shared with Gemini). Extra properties are rejected. IDs must match `^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$`; titles require a non-whitespace character. Descriptors do not expose workspace/account selectors or project IDs.

| Tool | Proposed Meta classification | Input | Successful output / side effects |
| --- | --- | --- | --- |
| `list_tasks` | Read, not sensitive | Optional `status`: `open`, `completed`, `all` (default `open`); `limit`: integer 1–50 (default 50) | Text content containing JSON `{tasks:[{id,title,status,revision}],count}`; Inbox summaries only; no task write |
| `get_task` | Read, not sensitive | Required `taskId` | Text content containing JSON `{id,title,status,revision}`; missing/out-of-scope access denied; no task write |
| `create_task` | Write, proposed non-sensitive | Required `mutationId`, `taskId`, `title` | Creates one Inbox task through transactional mutation engine; returns receipt data plus `status:"created"`, task ID/revision, or an explicit pending review result |
| `update_task` | Write, proposed non-sensitive | Required `mutationId`, `taskId`, `expectedRevision` integer ≥1, `title` | Renames one Inbox task; returns receipt data plus `status:"updated"`, task ID/revision, or `status:"proposed_for_review"` with plan/proposal information; protected rename is not applied before owner review |

Meta's reviewer determines final classifications. The actual MCP hints are readOnly=true for reads, false for writes; destructiveHint=true on **both** writes; idempotentHint=true; openWorldHint=false. Do not equate those conservative MCP hints with Meta's sensitive designation. Explain this discrepancy in review and verify the approved tool classification. There is no sensitive-write tool in the proposed four-tool submission. `delete_task` is not listed or callable for a Muse grant, regardless of generic older README/manifest content.

**Permissions and approval:** Next consent and Muse tool permission are separate. Current Next consent requires routine write as well as read, with no read-only selection; resolve or explain this gap before intake. Protected-title review in Next does not replace any approval Muse requires.

**Replay and concurrency:** Generate a fresh task ID and mutation ID for each deliberate create; a fresh mutation ID for each deliberate rename. For a transport retry, retain all exact arguments and IDs. Titles are not uniqueness keys. Use the current returned revision for edits. Do not retry a conflict by silently substituting a newer revision or claim a pending proposal is committed. Current authorization is checked again, including receipt replay.

**Status/errors:** Tool results use `content:[{type:"text",text:"<JSON>"}]`, with `isError` distinguishing errors. Handle `not_found`, `forbidden`, `invalid_request`, and mutation error codes; `revision_conflict` is mapped to tool error `conflict` on this Inbox path. Idempotency misuse may produce `idempotency_payload_mismatch`. Invalid/unknown tools or schema arguments use JSON-RPC errors, including `-32601` / `-32602`. HTTP authentication/grant/origin/protocol failures can occur before a tool result; valid initialized/cancelled notifications return empty 202, authenticated unsupported GET returns 405. Report failure/pending honestly. Do not automatically approve a proposal or repeat ambiguous authorization.

**Rate limits:** List response maximum is 50 tasks; this is not an API request-rate policy. No enforced/public request-rate quota was located in inspected gateway source. Final service quota, throttling response/retry policy, support escalation and uptime expectations are unresolved; do not invent limits or promise unlimited access.

## Data questionnaire working answers

Safe factual starting point, not finalized policy representations:

- Purpose: authorized Inbox reads, single-task capture and title rename for the signed-in Next workspace.
- Read data exposed by these Muse tools: task identifier, title, status and revision, plus list count. Write inputs: identifiers, title and expected revision. Transactional receipts/proposal references can be returned. Do not claim only title is processed: sign-in/account/client/session/grant/receipt data also exist.
- Architecture: Next's hosted Supabase gateway authenticates the dedicated OAuth client and checks the current owner-bound application grant; database task/receipt/change-event processing occurs server-side. Native Next synchronizes with its account workspace. Apple sign-in and Muse are additional participating providers.
- Never request unrelated projects or private Muse chat history. No credentials belong in tool responses or support drafts.
- Complete before submission: exact data categories and processors/regions, transport/at-rest guarantees, personnel access, storage/backups, retention windows, account deletion route and timelines, revocation effects versus deletion, incident ownership, subprocessor agreements, and matching public V2 policy/product terms. No claims of completed security certification, training prohibition compliance, data location or deletion SLA are made here.

## Dedicated reviewer account and synthetic seed plan

No account was created. Do not give reviewers Harsha's personal Apple account, device session, production vault or personal task data. Apple-only sign-in may require a separately designed reviewer access route; verify account sharing and sign-in requirements before provision. A screen recording alone does not replace an accessible reviewer account.

Prepare dedicated synthetic users **A** and **B**, with separate Apple/Next identities or a separately approved test sign-in mechanism. Document secure credential delivery using the authenticated intake, availability throughout review, builds, region, sign-in steps, recovery/MFA procedure and support coverage. Both must remain independent of owner credentials. No real payments are involved.

Seed with native Next under each account after sign-in; avoid SQL/admin inserts that bypass product paths. Use a new run tag each time, e.g. `MUSE-REVIEW-20261126-A`:

| Account | Seed item | Purpose |
| --- | --- | --- |
| A | Open Inbox task `[MUSE REVIEW] Prepare product review` | Positive list/get |
| A | Completed Inbox task `[MUSE REVIEW] Archived checklist` | `status:all` / completed read; completion seeded in native app, not claimed as connector action |
| A | Inbox task `[MUSE REVIEW] Owner wording` with a native owner correction protecting title | Protected rename review/pending |
| A | Project task `[MUSE REVIEW] Private project` | Inbox boundary negative test; keep ID in reviewer worksheet only |
| B | Inbox task `[MUSE REVIEW] Account B only` | Cross-user isolation |

Record synthetic task IDs and current revisions from the authorized owner/native view. Keep synthetic B ID as a negative target in A only; never use a personal task ID. Do not seed real messages or private vault content. Native UI cleanup later requires explicit owner review; delete is not a Muse tool in this submission.

## Reviewer run script — execute only after credential blocker is resolved

Run against the **actual submitted client/environment**, not merely the old custom pilot. Keep a sanitized worksheet: UTC timestamp, app/build, source/deployment SHA or version, client identifier, permission choice, JSON-RPC/tool name, synthetic mutation/task/proposal/receipt IDs, canonical revision, HTTP/tool result and native observation. Never retain tokens, callback authorization codes, cookies or passwords.

1. Verify portal configuration matches the reviewer brief and use the dedicated A account. Sign in to native Next and confirm A's synthetic Inbox. Open the connector's normal connect path, review the actual verified client and return origin, and explicitly approve the intended scope. Record denial as well as approval behavior in a separate attempt. Do not register/rebind clients or change hosted settings during review without the configured change procedure.
2. Initialize MCP and discover tools. Expect exactly `list_tasks`, `get_task`, `create_task`, `update_task`. Stop on missing credentials or discovery errors; capture only sanitized error/IDs and escalate. Do not keep retrying `custom.next` or reuse the historical successful-token-exchange report as fresh evidence.
3. List open tasks; list all; get A's seeded Inbox task. Confirm A's project task is absent. A request for the project task or B's task must return no task content and no write.
4. Create one task via Muse: “Add [MUSE REVIEW] Prepare the launch checklist to my Next Inbox.” Record the actual generated task/mutation IDs and receipt; observe exactly one record and matching revision in native Next. Reading server success alone does not establish native delivery.
5. Rename that task via Muse after reading its revision. Confirm receipt, canonical title/revision and native display. Replay the identical request once only when specifically testing transport idempotency; expect no duplicate task or second revision increment. Reusing a mutation ID for changed arguments must be rejected. Use distinct mutation IDs for each deliberate new write.
6. Test stale revision with a dedicated synthetic task and distinct mutation ID. Expect `conflict`, no blind overwrite and no false success. Test protected-title rename; expect pending review in Next and unchanged canonical title until the owner decides. Record proposal and owner decision separately.
7. Attempt unsupported delete, due-date/status/project fields and bulk actions; expect unavailable tool/schema denial, no effects, and accurate explanation. Do not expose generic server capabilities through the four-tool listing.
8. Let the submitted client's access token expire naturally under the documented provider configuration. Observe supported refresh/re-auth behavior and one subsequent real list plus native write confirmation. Record sanitized claims-validation findings via approved diagnostics, not tokens. No acceptance credit for a local fixture refresh.
9. Revoke A's Muse grant using the actual management/native flow. Record immediate denial of list, a new write and a replay of a previously successful write while the old credential remains otherwise unexpired. Verify existing tasks remain intact. Reconnect using the normal flow and explicit approval; confirm one new valid scope without silently reviving the old grant.
10. Independently connect B. Confirm B sees only B's synthetic data, that A/B cross-ID operations disclose no content, and B create/rename reaches B's native Inbox. Verify A's revocation leaves B's grant and unrelated assistant grants unaffected. Record client/connection identities without credentials.
11. Record actual Muse permission prompts for reads and proposed ordinary writes; verify denial makes no effect. Sensitive tools are outside this submission. Do not claim unattended/background operation from any interactive run.
12. Have a separate reviewer check the complete receipts, source/deployment identity and native evidence. Only then finalize directory text, submit after applicable authorization, and record the actual submission ID and portal/directory status. No identifier or status exists for this draft.

Example isolated JSON-RPC tool arguments for a **new** synthetic run (replace IDs each new run, retain them only for exact retries):

```json
{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"create_task","arguments":{"mutationId":"muse-review-new-run-create-01","taskId":"muse-review-new-run-task-01","title":"[MUSE REVIEW] Prepare the launch checklist"}}}
```

Use `get_task` for the actual revision; replace `1` below if it differs:

```json
{"jsonrpc":"2.0","id":11,"method":"tools/call","params":{"name":"update_task","arguments":{"mutationId":"muse-review-new-run-rename-01","taskId":"muse-review-new-run-task-01","expectedRevision":1,"title":"[MUSE REVIEW] Prepare the Friday launch checklist"}}}
```

These are review examples, not executed calls or preseeded data.

## Approval behavior

Meta says approval makes the connector discoverable in Muse. Treat final submission approval as approval to become discoverable after Meta review. Editorial featuring is separate. The actual directory client and credential flow still require validation.

[Muse Connector Platform](https://platform.muse.ai/) · [Connector guidelines](https://platform.muse.ai/docs) · [Connector terms](https://platform.muse.ai/terms)
