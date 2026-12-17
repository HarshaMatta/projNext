# ChatGPT planning pilot

Stage A adds two read-only tools to the existing seven on ChatGPT connections. Other providers retain their prior registries. This is an upgrade of the existing site, database and v2 gateway. No live rollout has been performed.

## Release checklist

1. Identify the current hosted project, deployed gateway SHA, Pages revision, endpoint and migration history. Confirm the OAuth client registry, existing audience and hook, callback URLs, allowed site origin, database role, cursor secret, quota headroom and verified current backup. Keep credentials in the existing secret store. Check for NX-077 changes before integration. The branch base 3979ef7 is a comparison point only. A hosted mismatch requires a fresh reviewed diff.
2. From the clean approved revision, prepare a forward bundle using the actual prior SHA. Review its manifest. Relative to 3979ef7 the only new migration is 20261217010000_chatgpt_planning.sql. It adds a private RLS table with no implicit grants. Stop for unexpected migration changes. Retain the previous function and static assets for rollback.

```sh
python3 tools/prepare_next_v2_deployment.py --project-url "$PROJECT_URL" --connection-upgrade-from "$DEPLOYED_SHA" --output-dir "$BUNDLE"
```

3. Obtain explicit approval for the exact migration set, gateway revision, publishing browser files and scoped smoke checks. No merge, new client, new infrastructure, paid upgrade, signing change or hook change is required by this feature. With that approval only, use the repository's CLI 3.1.0 procedure. Inspect the dry run before applying. The gateway itself verifies JWTs and live grants. Preserve its existing authentication configuration.

```sh
supabase db push --remote="$PROJECT_REF" --skip-vault --dry-run --workdir "$BUNDLE"
supabase db push --remote="$PROJECT_REF" --skip-vault --workdir "$BUNDLE"
supabase functions deploy v2 --remote="$PROJECT_REF" --no-verify-jwt --workdir "$BUNDLE"
```

4. Publish docs/connect/planning.js, manage.js and consent.css through the existing Pages process, preserving public config.json. Check the configured origin and reject unauthenticated requests. Verify default Inbox access, nine ChatGPT descriptors, unchanged legacy descriptors and unrelated provider scopes. Do not test destructive writes on personal data. On failure, restore prior browser files and the previously verified compatible gateway. Retain the additive table and receipts. Never roll back authentication to a weaker audience policy.
5. In [Manage assistant access](https://harshamatta.github.io/projNext/connect/manage.html) sign in with the existing Next account, open ChatGPT planning, select projects, enable schedule details and optionally all-project anonymous availability. Set America/New_York and daily hours such as 09:00-12:00, 13:00-17:00. Enter date exceptions as needed. Select “Next only” if intentionally ignoring Calendar. Save. Project selections grant names and targets, plus details if enabled. They never expand task CRUD. Clearing extra grants and saving withdraws them. Underlying grant changes invalidate the overlay.
6. Refresh the existing ChatGPT app's tool list and enable both reads if prompted. Workspace administrators may need to refresh and approve tools in the [app controls](https://help.openai.com/en/articles/12584461-connecting-custom-mcp-servers-in-chatgpt). Check the actual account controls before reconnecting. Reauthorization can change the grant and require renewed consent. Ask “Which projects can you see, and what is free tomorrow in New York?” Verify the date, scope and source caveats. The same owner page supports review of pending single-task updates and deletions. It cannot approve bookings.

## Isolated verification

Run against a clean checkout with the pinned local PostgreSQL image. No production URL is needed.

```sh
python3 tools/check_next_v2_auth.py --output-dir "$NEW_OUTPUT_DIR" --hosted-profile --forward-upgrade --domain-sync --mutations --native-title-replay
(cd supabase/functions && deno test --frozen tests/mcp_protocol_test.ts tests/mcp_transition_test.ts)
```

The closed-device test in supabase/functions/tests/mcp_test.ts uses signed requests and a restarted router. It checks grant withdrawal, isolation, duplicate project names, cross-midnight overlap, stale cursors and Calendar, both DST transitions, receipt retries and two sync clients. Native storage tests run separately. Physical signed device convergence and live ChatGPT remain unverified.

December 18 synthetic tool results, summarized in New York time, include two distinct projects named Research, a session ending at 00:30, an Application deadline at 10:00, busy intervals at 10:00–10:30 and 14:00–15:00 and a protected noon break. Hosted openings are 09:00–10:00, 10:30–12:00, 13:00–14:00 and 15:00–17:00. Missing Calendar preserves Next reads and makes openings unknown. Offline changes are always unverified. The owner API accepts busy-only snapshots with explicit availability and snapshot settings, UTC coverage bounds and a 15-minute freshness limit. There is no automatic EventKit uploader. Hours are a hosted connection preference, independent of device preferences. Projects have no distinct closed state in this schema. Deleted projects are excluded. Signed pages require the same scoped projection or a restart.

## Device-independent planning

Today PostgreSQL and the authenticated gateway can run task operations, review decisions and Stage A reads without either app. Unsynced outboxes, EventKit refresh and local preferences remain device-local. MakeTimePlan in Next/Next/RepositoryWorkspace/MakeTime.swift and its current preview UI run natively.

First test the same Swift solver compiled to [WebAssembly](https://www.swift.org/blog/swift-6.2-released/) in the [existing Supabase Edge runtime](https://supabase.com/docs/guides/functions/wasm). Supply immutable task and interval inputs, explicit clock and civil-time boundaries. Measure WASI imports, Foundation and timezone support, bundle size, cold start, CPU and memory before deciding. Preserve parity across deadlines, splits, DST and private occupancy. [Edge limits](https://supabase.com/docs/guides/functions/limits) include 2 seconds CPU and 256 MB memory. Confirm [included quota](https://supabase.com/docs/guides/functions/pricing) and fail closed on budget exhaustion. No Swift Wasm SDK is installed locally.

A Linux Swift container on [Render Free](https://render.com/docs/free) avoids Wasm conversion but sleeps after 15 minutes and can take about a minute to wake. It adds a provider and privacy boundary and may exceed interactive timeouts. No external service is authorized. A second independent planner would risk parity drift.

For Stage C use a separate explicit booking grant and a versioned, expiring server proposal. Show the exact immutable additions in a trusted hosted owner page if ChatGPT cannot attest confirmation. Under the workspace lock recheck connection, permissions, current revisions, deadlines, occupancy and freshness. Persist every session, feed entry and receipt in one transaction with unique proposal consumption and payload-bound replay. Test second-write rollback, competing approvals, grant loss and lost responses. Existing single-task approval does not establish atomic day approval.
