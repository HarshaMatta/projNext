# NX-063 — Hosted gateway deployment review

**Deployed with explicit user approval.** Project `qccanuremdtywpaelcwm`, exact bundle source `3be6964874d81044222097b4169b5a7933f8b396`. Hosted checks completed November 16, 2026 at 12:46 EST. `v2` is ACTIVE, the restricted runtime login is enabled, and all eight migration versions are recorded. PR #82 remains draft and NX-063 remains open. macOS UI tests are excluded at the user's request.

## Hosted deployment and checks

The verified pre-change backup was encrypted and retained in persistent local storage before hosted writes. Two read-only preflights compared the data/sequence hashes, schema, roles/ownership/ACLs/RLS, Auth interface, function inventory and secret names with the reviewed state; all matched. Installed CLI 3.1.0 then listed and applied exactly the eight approved migrations, using the existing postgres password without a JIT role. The reviewed runtime role, four gateway secrets and `v2` deployment followed.

All **23 hosted checks passed** with real provider-issued ES256 tokens (authenticated audience, reviewed issuer, 3,600-second lifetime):

| Hosted observation | Result |
|---|---|
| Anonymous `/me`, with and without publishable key | 401 from the gateway |
| Two authenticated `/me` profiles and own task creation/read/snapshot | 200; distinct owner-bound workspaces; each snapshot contained only its owner's test task |
| Foreign task reads, foreign workspace snapshots, cross-workspace mutation | 403 |
| Provider logout, retaining the identical unexpired JWT | Provider session row absent, `/me` and own task read both 401 |
| Other account after revocation | Session remained present; `/me` still 200 |
| Cleanup and final state | Both disposable users and their application data removed; ACTIVE function and reviewed least-privilege boundary rechecked |

The first smoke attempt omitted the required `workspaceId` query on an own-task source read and received 400. The documented rollback disabled the runtime login, revoked gateway membership and removed `v2`, preserving database/secrets. Both temporary accounts/data were removed. The request was corrected against the served implementation and existing contract tests. After the overnight interruption, a read-only comparison confirmed the expected rollback state, original Auth/public metadata, no unexpected users/sessions, and matching gateway-secret hashes. The same approved bundle was redeployed; no product source or migration changed. Supabase's provider-injected `SUPABASE_*` environment variables were attributable to the first deployment timestamp, rather than an external change; see [provider environment variables](https://supabase.com/docs/guides/functions/secrets).

The service-role credential was used only in memory after separate explicit user permission for confirmed disposable-account setup/revocation/deletion. No email was sent; no service-role key or access token was persisted. Temporary database password, plaintext runtime env and plaintext backup scratch were removed after encrypted recovery was reverified. Runtime credential recovery is encrypted beside the backup, with its key in login Keychain.

See [hosted results](NX-063/hosted-3be6964-20261116/hosted-smoke-report.json), [postdeployment boundary](NX-063/hosted-3be6964-20261116/postdeployment-report.json), [preflight](NX-063/hosted-3be6964-20261116/preflight-report.json), [initial failure/rollback](NX-063/hosted-3be6964-20261116/first-attempt-hosted-smoke-report.json), and [evidence hashes](NX-063/hosted-3be6964-20261116/hashes.json). The directory also retains migration dry-run/push, durable-retention, cleanup and retry reports. Raw user rows, test identities, tokens and credentials are excluded from committed evidence.

**Ready for user Sign in with Apple testing.** Public Auth settings enable Apple for `com.matta.Next`. Real Apple authorization/refresh and the ordinary native cross-client lifecycle remain unobserved. Backend checks do not complete those native acceptance items or independent review.

Review the [complete revised bundle](NX-063/review-hosted-3be6964/gateway-hosted-3be6964.tar.gz), [commands](NX-063/review-hosted-3be6964/deployment-commands.txt), [manifest](NX-063/review-hosted-3be6964/gateway-manifest.json), and [artifact hashes](NX-063/review-hosted-3be6964/hashes.json). Bundle archive SHA-256: `0f9cfa944dbe7adca8c89f2d0ff875f0c7c5e86153ec331822e9e25d261a6311`. It contains 36 files, including the manifest. The earlier `42d2d49` bundle is superseded for this hosted target and must not be deployed as-is.

## Hosted Auth boundary

The fresh-install bundle explicitly selects `supabase/hosted/migrations/20261105011000_auth_store_boundary.sql` in place of the historical canonical file at the same migration version. The manifest records both source paths and hashes. Historical migrations in the repository remain unchanged. This profile is permitted only while both `next_private` and `supabase_migrations.schema_migrations` are absent, as observed in the read-only preflight. An existing installation requires a separately reviewed forward upgrade; never repair its history to accept this variant.

The session lookup is a fixed, parameterized `postgres`-owned `SECURITY DEFINER` function in `next_private`, with `search_path=pg_catalog`. Only `next_gateway` receives execution. It checks the exact verified session ID, subject, OAuth client and expiry, and locks the matching provider session until the authorized transaction ends. A deleted session therefore rejects a still-signed JWT, and concurrent revocation retains the existing lock ordering. The gateway cannot assume the helper owner or query Auth directly. This follows [Supabase's supported private-helper pattern](https://supabase.com/kb/troubleshooting/permission-errors-when-granting-custom-roles-access-to-the-auth-schema-9e32e7).

The bundle creates no `next_auth_reader`, changes no managed Auth grants/policies/ownership, and no longer includes `provider_auth_policy.sql`. The actual backed-up Auth schema remained byte-identical, excluding generated dump restriction keys, after all eight migrations and runtime-role DDL were applied in a network-isolated local restore.

## Changes deployed under approval

- Applied the eight explicitly listed migrations: create `next_private`, its 30 application tables, associated types/functions/indexes/triggers/RLS, and migration history metadata.
- Created `next_gateway` (no login) and the restricted `next_gateway_runtime` login with `NOINHERIT`, `NOSUPERUSER`, `NOBYPASSRLS`, no role/database creation privileges, and gateway membership. Its generated password was provisioned as a client-side SCRAM-SHA-256 verifier and retained only in encrypted recovery storage.
- Set `NEXT_AUTH_ISSUER`, `NEXT_AUTH_AUDIENCE`, `NEXT_GATEWAY_DATABASE_URL`, and `NEXT_SYNC_CURSOR_SECRET`, then deploy the `v2` Edge Function. Platform legacy JWT verification is disabled; the gateway enforces issuer/JWKS, audience, live session and tenant authorization itself.

Only the approved bundle, disposable-account tests and documented rollback/retry were executed. No password reset, project reset, reverse migration or hosted database restore ran. No paid account action was required. The provider still lists no downloadable backup/PITR point; the verified scoped logical backup was retained before deployment.

## Validation at the exact bundle source

| Check | Result |
|---|---|
| Installed CLI 3.1.0 | Relevant remote/skip-vault/dry-run/deploy/secret flags verified against installed help; exact eight-file dry-run and push passed against a disposable loopback database URL |
| PostgreSQL 17.11 hosted privilege model | All eight bundled migrations and bundled runtime-role DDL passed as non-superuser `postgres`; type-check and lint passed |
| Signed-JWT authorization | 32 unit tests and 20 real-PostgreSQL steps passed; own task returned 200, another user's task returned 403, and the same JWT returned 401 after session deletion; neither denied request reached the handler |
| Broader backend/native components | Schedule 6 tests/8 steps, Apple OAuth adapter 18 steps, MCP 20 steps including production Swift/SQLite interruption replay, mutation JSON 6 tests, PostgreSQL mutations 25 steps, sync 11 steps passed |
| Historical profile regression | PostgreSQL 16.15 canonical migrations and backend authorization/mutation/sync suite passed |
| Deployment preparation | Three unit tests passed, including explicit variant provenance, file hashes, CLI flags and dirty-source rejection |
| Actual hosted schema/roles, restored locally | All eight bundle migrations and runtime-role DDL passed; Auth schema unchanged, helper owned by `postgres`, gateway direct Auth access denied, zero Auth-session policies |

Retained reports: [PostgreSQL 17.11](NX-063/review-hosted-3be6964/postgres17-report.json), [16.15 regression](NX-063/review-hosted-3be6964/postgres16-report.json), [actual-schema installation](NX-063/review-hosted-3be6964/restored-install-report.json), and [CLI](NX-063/review-hosted-3be6964/cli-3.1.0-report.json). Compressed synthetic test logs and help output are beside them. Token/private-key log checks passed. No new native UI or hosted sign-in execution is claimed.

The test image is pinned PostgreSQL 17.11, Debian `17.11-1.pgdg13+2`, digest `sha256:ff87138949ad9a46f32ff23bd6852b52ce024a13dffe9b4087be98292cdd3b4f`. Hosted PostgreSQL reports 17.11, service build `17.11.0.019`. The engine version matches; the local image does not reproduce Supabase's vendor patches or running Auth/Edge services. The HTTP tests use production authorization code and synthetic signed JWTs with a provider-schema/privilege fixture. A second installation test uses the actual exported provider schema/roles. Hosted gateway smoke checks are now recorded above. Real Apple sign-in/refresh and the native lifecycle remain pending.

## Verified recovery evidence

The project lists zero downloadable backups and PITR is disabled. `walg_enabled=true` alone does not establish a recovery point. The available route used the existing database password to export Auth/application state through the session pooler with hostname-verified TLS and the Supabase Root 2021 CA. No CLI JIT role was created. A held `REPEATABLE READ READ ONLY` snapshot supplied the data/hash queries and both `pg_dump` exports; roles were exported without password hashes. The temporary password file was deleted after verification.

The final export finished at `2026-11-16T04:29:24Z`. A disposable PostgreSQL 17.11 database restored the archive with `--single-transaction --exit-on-error`. It had no network and no host mounts, used tmpfs storage, and was removed afterward. All **27 tables, 82 rows and one sequence** matched. Schema definitions and effective ownership/ACLs/RLS, role attributes and membership capabilities matched independently. See the [sanitized recovery report](NX-063/review-hosted-3be6964/recovery-report.json).

Two local portability steps are explicit: membership grantors become the disposable bootstrap administrator because vanilla PostgreSQL cannot reproduce Supabase's implicit grantor authority; the original role SQL is retained unchanged. `public-baseline.sql` preserves the source PUBLIC schema privileges omitted by Supabase's initial-ACL dump baseline. ACL arrays are compared without locale-dependent ordering. The schema comparison excludes ACL command ordering, and the catalog comparison independently verifies the effective ACLs. These are local restore adaptations, with no source-project changes.

The verified archive is now retained encrypted under `/Users/harsha/Library/Application Support/Next/Recovery/Supabase/qccanuremdtywpaelcwm/20261116T042910Z/`, outside temporary storage and Git. Directory mode is 0700 and encrypted-file mode is 0600. `nx063-recovery.tar.gz.aesgcm` uses AES-256-GCM, with the key in this Mac's login Keychain. Independent key retrieval, authenticated decryption and the original archive SHA-256 `a9d2a42b6607f93d9fbd8a21f31d18a7fd424a96260862a07a09970ef424c6d9` were reverified. The encrypted file SHA-256 is `7b87e94282ad5171dd3829d4a88d30ad769b1afba29ed59edc251fb8a6687138`. `RECOVERY.txt`, `recover.py`, the Keychain access helper and recovery manifests are retained beside it. This is persistent encrypted storage on this Mac, not an offsite copy. The temporary plaintext archive/export and database password have been deleted. See [retention verification](NX-063/hosted-3be6964-20261116/final-retention-verification.json) and [cleanup](NX-063/hosted-3be6964-20261116/credential-cleanup-report.json).

Scope is `auth`, `public`, and `next_private` when present, plus roles without password hashes. Other managed schemas, Storage object bytes, deployed Edge code/configuration/secrets and original login passwords are excluded. It is a verified scoped logical restore, with the vendor-bootstrap adaptations above; it does not establish a full managed-project/PITR restoration or the future NX-074 native replay recovery gate. Supabase documents [logical backup/restore](https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore) and [database-backup scope](https://supabase.com/docs/guides/platform/backups).

## Rollout and remaining gates

The bundle uses CLI 3.1.0 `--remote=<ref>`, `--skip-vault`, `--env-file` and `--no-verify-jwt`. It documents local hidden password entry through `SUPABASE_DB_PASSWORD` for the existing `postgres` login, avoiding JIT-role provisioning. Docker `psql` replaces the unavailable local `psql` binary; runtime password entry is interactive. The CLI's platform-reference targeting was checked through read-only queries and installed help; migration push/dry-run was exercised only against the local database URL.

The approved rollout is complete. This fresh-install profile must not be reapplied to the now-installed schema; subsequent database changes require reviewed forward migrations. The documented stop remains: disable runtime LOGIN, revoke its gateway membership, remove the new function, and preserve database/outboxes. Database restoration requires a separate reviewed recovery decision; no reverse migration or hosted restore is authorized.

Next, the user tests Apple sign-in and the ordinary native account lifecycle. Keep NX-063 unaccepted and PR #82 draft until those observations and independent integration review are complete. No macOS UI automation is required for this handoff.
