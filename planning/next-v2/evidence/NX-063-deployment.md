# NX-063 — Hosted gateway deployment review

**Prepared only. No hosted changes executed.** Target: `https://qccanuremdtywpaelcwm.supabase.co`. Source: `42d2d497cd5da2eaf0845b3de96c1687d62b6689`.

Review [the exact commands](NX-063/review-42d2d49/deployment-commands.txt), [file and migration hashes](NX-063/review-42d2d49/gateway-manifest.json), and [the complete source bundle](NX-063/review-42d2d49/gateway-review-42d2d49.tar.gz). The copied gateway passes frozen Deno type-checking. Bundle SHA-256: `9e5cda7fbf7714ba94ca1fb826ec82597342316740896176b9e6e12eb66d4cb5`.

Approval covers applying the reviewed missing migration set, the Auth session reader/locker policies, a restricted `next_gateway_runtime` database login, gateway secrets and the `v2` function. First inspect the actual migration history, Auth schema and existing roles and take a restorable backup; reconcile differences before applying. The current session has the publishable configuration, but no authenticated Supabase CLI or administrator database connection. Keep administrator credentials and generated secrets outside chat and the repository.

The function verifies issuer/JWKS, audience, live session and authorization itself. Its deployment disables the platform legacy JWT check; anonymous calls must still return gateway `401 invalid_token`. The database pool uses the restricted runtime login, TLS, and transaction-local `next_gateway` role. Required secrets and smoke checks are listed in the bundle.

On a failed authentication/isolation/integrity check, disable the runtime login and revoke its gateway membership, then remove the newly deployed function or restore the previously recorded function/configuration. Preserve the database and outboxes. Database rollback or restoration requires a separate recovery decision.

After approved deployment, run real Apple sign-in/refresh and the ordinary Release lifecycle using disposable accounts. Keep NX-063 unaccepted until independent review. macOS UI tests are excluded from the current work at the user's request.

The local prepared bundle is `/private/tmp/nx063-gateway-review-42d2d49/`. It can be regenerated from the recorded clean commit using `python3 tools/prepare_next_v2_deployment.py --project-url https://qccanuremdtywpaelcwm.supabase.co --output-dir /private/tmp/NEW-REVIEW-BUNDLE`.

Deployment flags were checked against [Supabase function configuration](https://supabase.com/docs/guides/functions/function-configuration), [API key migration guidance](https://supabase.com/docs/guides/getting-started/migrating-to-new-api-keys), and [the CLI reference](https://supabase.com/docs/reference/cli/introduction).
