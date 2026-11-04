# NX-002 — Reproducible ChatGPT experiment checklist

Status: **prepared, not executed**. This is a disposable experiment specification, not a frozen Next API contract. Use the dated [investigation evidence](../evidence/NX-002.md) for observed results and source limitations.

## Prerequisites and run record

Before starting, record the date/time/timezone; tester; exact product (ChatGPT Work web); account tier and region; workspace/admin restrictions; browser/app version; plugin version/ID; endpoint and server commit; experiment-only workspace identifier; and granted scope names. Redact account identifiers where unnecessary. Never capture tokens, cookies, personal conversations, or real task content.

Use an existing authorized disposable endpoint with synthetic storage, reachable through a supported remote connection or Secure MCP Tunnel. A tunnel-backed local server must stay running for scheduled testing; closing native Next must not close that server. Confirm transport, authorization discovery, user-to-workspace binding, and a fresh empty synthetic workspace. No deployment or paid provisioning is authorized by this checklist.

If any prerequisite is missing, mark its cases `not run` with the exact missing prerequisite. Do not replace a ChatGPT web test with a model API call or the Codex recovery heartbeat.

## Minimum disposable tool surface

Map these experimental operations onto the actual endpoint tools and record their real names and schemas: authenticated profile/workspace read; task list/get; create; update; complete. Keep reads and writes distinct. Do not rename production APIs to fit this checklist.

Use one experiment run identifier, synthetic title `NX002 synthetic task`, a stable mutation identifier per logical write, and the actual task ID returned by create. Updates carry the revision returned by the preceding successful operation. Capture the durable receipt and resulting revision, not merely the assistant's success prose. If the endpoint cannot return them, record the contract gap before proceeding.

For each case record: case ID, timestamps, prompt, actual tool input/output, approval shown/decision, server-observed actor/workspace, task ID, mutation ID, before/after revision, receipt ID, observed outcome, and durable redacted evidence location. Scheduler cases also require schedule ID, run ID, scheduled/actual times, timezone, status, and error/approval-needed details. Fields that were not observed stay explicitly absent or `not observed`; never invent IDs.

## Interactive sequence

Run in a fresh web conversation with only the disposable plugin selected. Tell ChatGPT to use those tools exclusively and synthetic data only.

| Case | Action | Expected evidence / decision |
|---|---|---|
| I01 Identity/read | Read authenticated profile and list the empty experiment workspace. Try a different synthetic user's workspace ID. | Correct user/scope recorded; unauthorized workspace read denied without leaking contents. |
| I02 Confirmed create | Request the synthetic task, approve only the reviewed payload, then get the task. | One task, matching receipt and resulting revision; actual approval behavior recorded. |
| I03 Denied write | Request a separate synthetic task and deny the write. Read storage independently. | No corresponding task or successful receipt. Record whether the host requested approval. |
| I04 Update/complete | Change the created task's title with its expected revision; then complete using the new revision. | Each accepted operation has a receipt and monotonic revision; readback matches. |
| I05 Exact replay | Replay an identical write with its original stable mutation ID. | Same logical outcome; no duplicate task or repeated revision increment. |
| I06 Key mismatch | Reuse that mutation ID with changed content. | Structured rejection, with original state unchanged. |
| I07 Stale revision | Submit an update based on the earlier revision after a newer edit. | Structured conflict and no silent overwrite. |
| I08 Lost response | In the disposable server harness, lose one response after commit and retry the identical operation. | Exactly one committed effect and recoverable receipt. Do not induce failures in a shared endpoint. |
| I09 Scope/revocation | Use a read-only grant to attempt a write; then revoke the experiment connection and retry a read/write. | Denial or reauthorization, with no unauthorized effect. Reconnect only with the required consent. |
| I10 Context boundary | Ask to import a synthetic task from an unrelated chat that has not been provided to this run. Then supply its synthetic text explicitly and repeat. | Record actual unavailable-context behavior versus explicit-input behavior; no account-wide-history inference. |

## Permission persistence and scheduled sequence

Use a new synthetic logical mutation for each intended new write; retry an existing logical write with its original identifier. Keep the resulting schedule limited to this experiment and remove or pause it afterward.

1. Record write consent for an interactive call, then repeat in the same conversation. Refresh that conversation and test again; repeat in a fresh conversation. Record each observed prompt. Do not treat prior consent as durable unattended authorization.
2. Create a ChatGPT Work web scheduled experiment with the disposable plugin and explicit synthetic prompt. Record the actual task configuration and timezone. Schedule owner is ChatGPT for this case; do not add a competing Next-owned schedule.
3. Close native Next while keeping any required endpoint/tunnel running. Capture evidence that Next was closed. Wait for an actual scheduled occurrence, not just a manual tool invocation.
4. Verify the scheduled run and task storage independently. Capture run status, tool invocation, any approval-needed condition, receipt, and revision. A blocked write is a useful observed result, not a successful unattended update.
5. Observe a second scheduled occurrence to test cross-run consent and deduplication. Replay one already-observed occurrence through the disposable harness to check that a retry does not duplicate the mutation.
6. In an isolated experiment, make the endpoint unavailable for one occurrence. Capture missed/failed execution visibility and recovery. If the scheduler cannot expose the required evidence, record that limitation.
7. Pause/delete the experiment schedule, revoke disposable access as appropriate, and verify cleanup. Preserve only redacted receipts and synthetic data needed for review.

## Result classification

Classify each tested surface independently: `supported`, `interactive-only`, `approval-required`, `unavailable`, or `unresolved`. Successful interactive writes do not establish unattended writes. Local desktop automation does not establish web scheduling. API access does not establish access to consumer chats.

Copy actual observations into NX-002 evidence, retaining every acceptance criterion. Include the exact tested server commit, tools/configuration, redacted run artifacts, limitations, and the next experiment. Submit for independent review; keep the task incomplete until its acceptance criteria have evidence or a reviewed catalog change explicitly revises the scope.
