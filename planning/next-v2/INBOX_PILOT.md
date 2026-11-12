# Inbox pilot promise

Product decision for NX-071. Scope is one nonrecurring Inbox task in the signed-in workspace. **Awaiting verification** means the action is in the intended pilot and needs the evidence below. **Unavailable** means the surface should hide the action or explain where the user can perform it. **Supported** requires an executable check and a passing observation at the advertised entry point.

| Action | Mac | iOS | App Intents | ChatGPT |
|---|---|---|---|---|
| Capture | awaiting verification | awaiting verification | awaiting verification | awaiting verification |
| Edit title | awaiting verification | awaiting verification | unavailable | awaiting verification |
| Edit deadline | awaiting verification | awaiting verification | unavailable | awaiting verification |
| Complete | awaiting verification | awaiting verification | awaiting verification | awaiting verification |
| Reopen | awaiting verification | awaiting verification | awaiting verification | awaiting verification |
| Reviewed delete | awaiting verification | awaiting verification | unavailable | awaiting verification |
| Work offline | awaiting verification | awaiting verification | awaiting verification | unavailable |
| Authorize assistant | awaiting verification | awaiting verification | unavailable | awaiting verification |
| Revoke assistant | awaiting verification | awaiting verification | unavailable | unavailable |

**Pending and conflicting edits.** Mac and iOS accept one pending write per task. Keep the intended value visible with a pending indicator across quit and reopen. Other tasks remain usable. Unlock the task when the matching canonical revision arrives. On a same-field conflict, show the local draft and the current server value. The owner can discard the draft or explicitly reapply it against the current revision. An Intent that stages a write reports pending until confirmation.

**Assistant changes.** A current Inbox grant permits routine single-task changes to unprotected fields. Destructive requests and changes to protected fields require owner review. Keep the confirmed title visible until the owner decides the exact proposal. An owner correction protects that field until the owner re-enables assistant changes. The owner revokes in account settings. Check the grant on the next action, including a retry of a previously successful request. Mac and iOS deletion previews require explicit confirmation.

**Evidence required to promote a cell**

- **Mac and iOS · NX-063.** Run each ordinary window action from an empty, account-bound store. Observe its receipt and matching revision on the other client. For offline use, capture, terminate, reopen and reconnect before editing again. For conflicts, interrupt a title edit and exercise discard and reapply. Existing Mac window and synthetic iOS UI tests cover portions of this sequence. NX-060 supplies the unfiltered Mac regression. [Mac checks](../../Next/NextTests/RepositoryTaskWindowTests.swift) · [iOS checks](../../Next/NextRepositoryUITests/RepositoryTaskFlowsUITests.swift)
- **App Intents · NX-060, NX-063, NX-069.** Run the capture and completion tests in process, then invoke capture, complete and reopen from Shortcuts and inspect the ordinary window. For offline use, verify durable pending state, restart and eventual confirmation. Device evidence is required for each advertised Siri, background or locked-device mode. Other actions direct the user to the ordinary app. [Intent checks](../../Next/NextTests/AppIntentsTests.swift) · [Historical receipt](evidence/NX-034/test-receipt.json)
- **ChatGPT and account settings · NX-072, NX-065.** Submit the same protected-title edit over REST and MCP using equivalent grants. Expect the same review decision, then approve and decode one canonical change. For each hosted task action, trace a real provider invocation through its receipt to the reopened native app. Verify hosted consent from each advertised entry point, and revocation from each native settings surface followed by a refused provider retry. Closed-app claims need a real unattended trigger with both clients closed. [MCP checks](../../supabase/functions/tests/mcp_test.ts) · [Proposal checks](../../supabase/functions/tests/postgres_provenance_and_proposals_test.ts)
