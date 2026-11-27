# Next — Gemini Connected Console package

## Listing fields

Connected app name: **Next**

Description (18 words):

Capture tasks in your Next Inbox, review what is there, and rename tasks as your plans become clearer.

Capabilities (paste as separate entries):

- Add a task to your Next Inbox
- Review tasks in your Next Inbox
- Rename a task in your Next Inbox

Example prompts (paste as separate entries, without bullets or quotation marks):

@Next add a task called Prepare the launch checklist to my Inbox

@Next show the tasks in my Inbox

Rename Prepare the launch checklist to Review the launch checklist in Next

Connection type: **MCP server**. Target product: **Gemini only**, with English and United States as proposed initial targeting, subject to owner choice and account availability. Do not expand to Search or Android MCP by implication. Category: select the exact available productivity/task-management category only after inspecting the existing Console app; category is immutable, and the public guide does not establish the account-specific option. Do not recreate an existing app to guess a category.

Publisher candidate: **Harsha Matta**, pending Console identity.
Website: https://harshamatta.github.io/projNext/
Support: https://harshamatta.github.io/projNext/connect/support/
Privacy: https://harshamatta.github.io/projNext/connect/privacy/
Terms: https://harshamatta.github.io/projNext/connect/terms/
The policy URLs are release candidates pending owner review and publication.
Upload the included `Next-512.png`.

## Official field and review constraints

Description: one sentence, fewer than 30 words. Icon: 512×512 PNG/JPEG, at most 1 MB. Supply three capabilities and three examples, including two leading @Next examples and one natural mention. Require user-delegated OAuth, app-specific redirects, developer authentication for tool sync, a seeded reviewer login without 2FA, and Gmail preview testers. Preserve the synced version snapshot. Review locks the submitted version; approval yields Ready to publish and a separate Publish action. Saving completed configuration exposes it to configured preview testers. [Registration guide](https://developers.google.com/connected-apps/gpc/perform-the-steps), checked 2026-11-26.

A registered developer account, appropriate Connected Apps permissions, administrator acceptance of program terms, and a publicly reachable HTTPS Streamable HTTP endpoint are prerequisites. Domain verification needs root `/.well-known/google-connected-apps`, direct HTTP 200, no redirect. [Prerequisites](https://developers.google.com/connected-apps/gpc/prerequisites), checked 2026-11-26, page updated 2026-10-30. The public program remains preview; access is phased. [Platform overview](https://developers.google.com/connected-apps), checked 2026-11-26. No fee was established by these documents; do not equate Google AI Pro coding quota with Connected Console eligibility or promise free registration/hosting.

Portal: [Connected Console](https://connected.google.com/console). [Apply for preview](https://connected.google.com/console/help/?apply=) if the publisher account lacks developer access.

## Exact integration scope and tools

The candidate repository advertises four Inbox tools to connections bound to provider Gemini:

| Tool | Supported action | Required arguments | Google confirmation |
|---|---|---|---|
| list_tasks | Lists Inbox tasks and revisions; status open/completed/all, limit 1–50 | none | Read-only |
| get_task | Reads one Inbox task title, status and revision | taskId | Read-only |
| create_task | Creates one Inbox task and returns a receipt | mutationId, taskId, title | Required; destructiveHint true |
| update_task | Renames one Inbox task with revision checking; protected titles may require owner review | mutationId, taskId, title, expectedRevision | Required; destructiveHint true |

All tools reject extra arguments. Reuse the same mutation ID and identical arguments on transport retries; use a new ID for a deliberate new write. This listing does not advertise completion, deletion, dates, scheduling, projects, attachments, native device actions, background jobs or access to private Gemini conversation history. The model supplies only the task title or identifier needed for the requested operation. Existing application grants and owner policies remain authoritative after Google confirms an action.

Request no tool context signals: location and locale are unnecessary for these structured Inbox operations. Freeze the exact four-tool schema, descriptions, instructions, protocol version and endpoint with the Console version. Google supports MCP through 2025-11-25 and Streamable HTTP POST; dynamic schema changes risk breaking registered versions. [Integration standards](https://developers.google.com/connected-apps/mcp/server-optimization), checked 2026-11-26. Keep write-confirmation flags; do not promise silent writes. The current initializer lacks an instructions field; record the Console scan result and, if warning/fix requires it, handle that as a claimed implementation change rather than claiming this draft installed instructions.

Suggested server instructions for review, not installed:

This service provides the authenticated user access to tasks in their Next Inbox. It supports reviewing tasks, creating one task, and renaming an existing task. Account permissions and protected changes are enforced by Next. Successful writes return receipts; a pending approval is not a completed write.

Application grant in this source: Inbox included, no project IDs, exactly read and routine_write. OAuth scopes are a separate layer; discovery advertises openid, profile, email, phone and offline_access, but the configured Console request scopes must be inspected rather than assuming every advertised scope is requested or required. Do not copy an invented tasks:write scope. Use a separate pre-registered Console client and all six exact callback URLs copied from its credential screen, maintaining the personal pilot client unchanged. The public metadata does not advertise DCR, so pre-registration is the concrete supported route to investigate. [OAuth guide](https://developers.google.com/connected-apps/mcp/oauth) and [troubleshooting](https://developers.google.com/connected-apps/gpc/troubleshooting), checked 2026-11-26. The troubleshooting guidance specifies exact app callbacks; never register literal wildcard templates from the general OAuth guide.

## Paste-ready reviewer instructions

This integration lets you list, inspect, create and rename tasks in your own Next Inbox. Review uses synthetic data only. A separate seeded Next reviewer account and an independent second user will be supplied securely with login/reset instructions; credentials are intentionally absent from this document. No personal workspace or Apple account password is shared.

1. Sign in to consumer Gemini using an eligible Gmail account already added as a tester for the Console app. Open Settings & help → Connected apps and connect Next. If the listing has just been enabled, allow up to ten minutes for visibility.
2. Complete the supplied Next login. Review the application permission screen: Inbox read and routine-write, no projects. Deny once; verify no connection can read tasks, then restart linking and approve.
3. Run @Next show the tasks in my Inbox. Expect synthetic seeded titles and no task from another account.
4. Run @Next add a task called Prepare the launch checklist to my Inbox. Complete Google confirmation. Expect a committed receipt and a single new task. If Next reports pending owner approval, complete the review in Next before expecting the task to change.
5. Run Rename Prepare the launch checklist to Review the launch checklist in Next. Complete Google confirmation. Verify the renamed task by a fresh Inbox read, including the resulting revision. Renaming a protected task must preserve owner-review behavior.
6. Exercise each remaining example prompt and a fresh explicit @Next invocation. Capture failures and user confirmations, not merely assistant success wording.
7. Verify token refresh after the documented token expiry without fresh user authentication, then revoke the Console connection using Next access management. A subsequent request must fail; do not describe Gemini unlink alone as proof of server revocation. Reconnect through fresh consent and verify a read. Check the personal pilot connection remains independent.
8. Repeat a read under the separately seeded second user. Verify account A cannot access account B task IDs. Record the exact Console app/client/version/callback set and tool snapshot used throughout.

Proposed synthetic seed, not provisioned: Buy printer paper; Review onboarding notes. The launch-checklist task is created during review. Add one protected task fixture for owner review and a distinct second-account-only task. Seed explicit IDs/revisions in the evidence record after setup; do not manufacture live IDs now.

## Connection verification

The current host returned HTTP 404 at the required root challenge. Generate the Console-specific challenge and copy the actual callback set before choosing an endpoint or changing any registration. The setup requires both a developer account for tool sync and an independently usable seeded reviewer account. The current Apple sign-in experience has not met the latter requirement.

After the exact Console app passes review, select Publish in the Releases card to make it public. Keep the approved tool snapshot with the published version.
