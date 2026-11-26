# Muse Inbox Preview — Acceptance Evidence (Milestone 1)

Status: **local backend implementation and grant cleanup tested; ready for hosted configuration (M2)**

- Owner / agent identity: `Antigravity:muse-inbox-preview`
- Scope and feature branch: `codex/muse-inbox-preview`
- Base commit: `02dd5b171ccf01e1c6f3cc040f93f3ada3e14985` (`origin/main` / PR #109)
- Exact tested commit: `12d5f8f64bf56e54075b9a41f723a1fdbbd3e0ba`
- Clean source tree verified: `source_dirty: false`
- Disposable test endpoint: Disposable Docker PostgreSQL 17 (`postgres:17.11@sha256:ff87138949ad9a46f32ff23bd6852b52ce024a13dffe9b4087be98292cdd3b4f`)
- Verification test suite: `supabase/functions/tests/oauth_connection_test.ts` and `supabase/functions/tests/browser_consent_test.ts` via `tools/check_next_v2_auth.py`
- Verification receipts: [verification.json](MUSE-INBOX/verification.json)

---

## Scope & Status Distinction

| Scope | Status | Notes |
|---|---|---|
| **Local Gateway Implementation** | **VERIFIED** | Multi-client registry, exact redirect enforcement, 4 Inbox tools, transactional mutations, and owner revocation isolation passed all suites in disposable PostgreSQL 17. |
| **Simulated Inbox Task Lifecycle** | **VERIFIED** | Task creation, listing, retrieval, and renaming under persistent ordinary write permissions verified with synthetic client tokens and idempotent mutation receipts. |
| **Grant Cleanup & Reconnect Safety** | **VERIFIED** | Generalized `docs/connect/assistant-access.js` and `manage.js` to purge remembered GoTrue grants on revocation for both Gemini and Muse. 9 browser consent unit tests pass. |
| **Production Callbacks & OAuth Setup** | **VERIFIED (LIVE OBSERVATION)** | Official callback observed directly in Muse chat: `https://agent.meta.ai/api/hatch/oauth/callback`. Muse confirmed OAuth 2.0 PKCE (`auth_method: none`, no secret, DCR unsupported), requesting a preregistered `client_id`. |
| **Hosted Supabase Configuration (M2)** | **PENDING** | Migration `20261122180000_bind_oauth_consent_muse_provider.sql`, public OAuth client registration, audience mapping, and Edge Function v7 deployment ready to execute in M2. |

---

## Local Verification Checklist

- [x] **Branch Isolation & Clean Lineage**:
  - Preserved `feature/muse-inbox-preview` untouched.
  - Cut `codex/muse-inbox-preview` directly from `origin/main` (`02dd5b171ccf01e1c6f3cc040f93f3ada3e14985`), incorporating PR #108 squash and PR #109 grant-cleanup.
  - Zero squash-merge duplicate conflicts; PR #109 `fetcher = fetch` injection preserved intact.

- [x] **Grant Cleanup Generalization**:
  - Implemented `docs/connect/assistant-access.js` with `pendingAssistantSignIns` and `finishAssistantRevocation` supporting both `"gemini"` and `"muse"`.
  - Maintained complete backward compatibility in `docs/connect/gemini-access.js`.
  - Updated `docs/connect/manage.js` to clear GoTrue grants via `DELETE /auth/v1/user/oauth/grants?client_id=...` upon revoking Muse, eliminating the Remembered-Consent Reconnect Trap (HTTP 409).
  - Added 3 new unit tests in `browser_consent_test.ts` (9/9 passed).

- [x] **Simulated Milestone 1 Task Operations Verified (Local PostgreSQL 17)**:
  - **List tasks**: `list_tasks` returns open Inbox tasks with current revisions.
  - **Create task**: `create_task` creates `[MUSE TEST] Draft project roadmap` (`taskId: "muse-task-roadmap"`, `mutationId: "mut-muse-create-roadmap"`) at revision 1 with receipt. Identical re-execution returns identical cached receipt (idempotency). Tampered payload rejected with `idempotency_payload_mismatch`.
  - **Get task**: `get_task` fetches task title, status, and revision. Ungranted project tasks rejected.
  - **Rename task**: `update_task` renames task to `[MUSE TEST] Finalize project roadmap` (`mutationId: "mut-muse-rename-roadmap"`, `expectedRevision: 1`) to revision 2 with receipt. Stale revision edit rejected with `conflict`.
  - **Delete boundary**: `delete_task` returns RPC error `-32601` (tool unavailable for this connection).

- [x] **Revocation & Grant Isolation**:
  - Owner deletes Muse connection via `DELETE /v2/connections/:id`.
  - Subsequent Muse MCP requests return HTTP 403 `forbidden`.
  - ChatGPT and Gemini connections remain active and unaffected.

---

## Migration History Reconciliation (`20261120020000_bind_oauth_consent_provider.sql`)

- **Applied in PR #108 (`9dd09f587a02dc2ca9032558b0b052bb0a5fbf62`):** `supabase/migrations/20261120020000_bind_oauth_consent_provider.sql` was pushed to hosted production (`qccanuremdtywpaelcwm`) without a trailing `COMMIT;` (`sha256: 7285c66798863c907c7bca050cbb3fb1e862743e287e5ae5320dd2f4dbdd1966`).
- **Amended in PR #110 (`1a43b8a61a6357b430e9ac3c421b6c986a8b7bcd`):** `COMMIT;` was appended in place (`sha256: 9787629649dcf70e54633b4a915e244d98b15d8638dce3775a998248a53de273`) so `tools/check_next_v2_schema.py` passed.
- **Reconciliation:** Restored the exact PR #108 bytes at `supabase/hosted/migrations/20261120020000_bind_oauth_consent_provider.sql` (`sha256: 7285c66798863c907c7bca050cbb3fb1e862743e287e5ae5320dd2f4dbdd1966`) while keeping the `COMMIT;`-terminated canonical copy in `supabase/migrations/` for CI schema validation. `tools/prepare_next_v2_deployment.py` selects `supabase/hosted/migrations/20261120020000_bind_oauth_consent_provider.sql` for future forward-upgrade bundles and records both hashes in `migration_sources`.
- **Production rule:** Never re-run `20261120020000_bind_oauth_consent_provider.sql` or repair `supabase_migrations.schema_migrations` on `qccanuremdtywpaelcwm`.
