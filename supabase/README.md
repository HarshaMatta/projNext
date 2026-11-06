# Next V2 local database foundation

This is the NX-010 storage foundation for the accepted NX-005 contract at main
`d83813abe67f2dbef66690645b242937b3c163a1`. No hosted project is configured and no
remote migration is applied.

Run from a clean task checkout with Docker running and the pinned PostgreSQL 16
image already available:

```sh
rtk proxy python3 -B tools/check_next_v2_schema.py --output-dir /private/tmp/next-v2-schema-check
```

Install the pinned contract validator dependencies from `planning/next-v2/contracts/requirements-validation.txt` first. The directory must be new. The runner uses no network, ports, host bind mounts or
personal data. PostgreSQL data exists only in container tmpfs. It destroys the
container in a finally block, retains logs and a synthetic dump outside the
checkout, records the exact source/migration/fixture hashes, and fails if source
changes during the run. `--allow-dirty` is for development; accepted evidence uses
a clean commit. CI fetches the pinned public image first, then runs this same
offline engine. This proves SQL behavior; its tiny `auth.users` table is only a
Supabase interface fixture, not a real identity provider or hosted Supabase test.

See [the complete frozen field mapping](STORAGE_MAPPING.md) and machine-checked `storage-contract.json` for every canonical property and its purge scope. SQL projections in the test fixture validate typed readback against the frozen schemas. Full nested JSON is preserved; service validation remains required.

## Storage mapping

| Contract data | Storage |
| --- | --- |
| Account/personal workspace | `accounts`, `workspaces`: UUID Supabase subject, one workspace per subject |
| Domain metadata and lifetime deletion identity | `entities`: workspace-wide non-reusable opaque ID, immutable type, revision, timestamps, trash cutoff |
| Projects, tasks, work sessions | Typed `projects`, `tasks`, `work_sessions`; task due date/instant remains separate from session timing |
| Explicit recurrence | `recurrence_rules`, task rule/key/index; both occurrence key and index unique within a workspace/rule |
| Sources and import preservation | `source_refs`, `import_sessions`, stable `import_mappings`, purge-scoped `import_evidence` |
| Correction state | `field_states`, separate from expiring history; includes aggregate `sessionTiming` |
| Current connector grants | `connections`, explicit `connection_projects`; no implicit future-project scope |
| Review and runs | `effect_plans`, `plan_targets`, `proposals`, `proposal_sources`, `sync_runs` |
| Minimal replay and retained feed | `mutation_receipts`, `change_events`, `task_history`, `snapshot_leases` |
| Project-scoped deletion delivery | Lifetime `entity_project_scopes` plus Inbox marker |

Canonical record metadata joins `entities` to its typed payload on workspace/id.
Generated type columns and composite foreign keys prevent wrong-type and
cross-workspace references. Deferred constraints require one payload for an
unpurged entity and no payload for a purged entity at commit. Purged identities
cannot be restored, modified or reused. A restore must retain the same ID and
advance revision before the strict 720-hour cutoff. Physical payload deletion
requires a corresponding permitted purge transaction. All revision/sequence
values are JavaScript-safe integers.

Native/import preservation stores real SQL dates and instants, nullable historical
completion, legacy unlinked recurrence, and unresolved local session intervals.
It never infers series links or assigns an unknown timezone. JSON is used for
bounded heterogeneous plan effects, recurrence templates, schedule configuration,
evidence and retained historical records; API/domain validation must validate
those full frozen schemas, not just their SQL object/array shape.

## Trusted gateway boundary

Neither `anon` nor `authenticated` can use `next_private`, read/write its tables
or execute its functions. The migration creates only the unprivileged
`next_gateway NOLOGIN NOBYPASSRLS` role. It does not create a server login, secret,
cloud resource, or role membership. Future deployment must explicitly allow a
trusted server connection to select this role. A general Supabase service-role
Data API key is not the application mutation boundary.

After JWT signature/issuer/audience/expiry/client verification and authoritative
session validation, the trusted adapter can set transaction-local verified
subject and look up that subject's one workspace. SELECT on workspaces permits
only this owner-subject lookup. Domain reads and all workspace writes still
require the matching verified workspace context:

```sql
BEGIN;
SET LOCAL ROLE next_gateway;
-- Bind parameters from verified identity, never from caller actor/account flags.
SELECT set_config('next.subject', $1, true);
SELECT id FROM next_private.workspaces WHERE owner_user_id = $1::uuid;
SELECT set_config('next.workspace', $2, true);
-- Check and lock current connector grants and scoped targets before domain work.
COMMIT;
```

FORCE RLS provides tenant isolation, including when context is absent or a caller
selects another user's workspace. It does not implement application project
grants, proposal approvals or field protection. Those remain mandatory service
checks in the same transaction as effects. No endpoint may expose arbitrary SQL
or permit request bodies to set these GUCs.

`allocate_sequence` updates and locks the workspace row until commit, ordering
feed allocation within that workspace. The future mutation service must perform
domain changes, revision checks, grant rechecks, receipts and change events in
that same transaction. The schema is not an implementation of NX-012/NX-013.

Receipts contain no plaintext request body and cannot be updated/deleted by the
gateway role. They deliberately have no FK to expiring change events. History
and feed rows carry 2160-hour retention cutoffs; snapshot leases last at most
24 hours. Lifetime markers may retain only IDs/type/revisions/deletion/scope
metadata. The complete cross-surface purge worker, protected-field transitions,
snapshot materialization, cursor signing, source reconciliation, recurrence
generation, account deletion/export and purge-safe backup recovery remain
service/operations work. The local dump/restore rehearsal does not prove those
future production operating procedures.

## Forward migrations and evidence

The runner applies each migration plus its hash ledger insertion in one SQL
transaction. Repeating the set is a no-op; changing an already-applied migration
is rejected. Add new forward files after integration instead of editing applied
migrations. It restores a real custom-format pg_dump into another empty database,
compares all private-table content exactly and checks restored RLS behavior.
Synthetic fixtures cover Unicode, dates/instants, legacy recurrence, unknown
completion times, unresolved sessions, stable mappings, grants, proposals and
run records. Assertions exercise constraint failures, real roles/RLS, restoration,
non-resurrection, receipt/history separation and rollback of orphan metadata.

## Auth compatibility boundary

The helper targets the four selected `auth.sessions` columns from Supabase Auth
v2.197.0. The [session creation migration](https://github.com/supabase/auth/blob/v2.197.0/migrations/20220811173540_add_sessions_table.up.sql),
[not-after migration](https://github.com/supabase/auth/blob/v2.197.0/migrations/20221114143122_add_session_not_after_column.up.sql),
and [OAuth client migration](https://github.com/supabase/auth/blob/v2.197.0/migrations/20250904133000_add_oauth_client_id_to_session.up.sql)
provide that interface. The provider's [RLS migration](https://github.com/supabase/auth/blob/v2.197.0/migrations/20240612123726_enable_rls_update_grants.up.sql)
enables RLS on sessions and does not create an application-reader policy.
Consequently column privileges alone are insufficient: the unprivileged helper
returns no sessions under provider default-deny. This is exercised explicitly.

`tests/auth-helper.sql` adds **test-only** SELECT and UPDATE-visibility policies to
exercise the helper. `FOR SHARE` needs UPDATE privilege on one column and UPDATE
row visibility; `WITH CHECK(false)` rejects an actual UPDATE. The fixture proves
that the reader cannot modify even `id`, cannot update `user_id`, cannot bypass
RLS or log in, and cannot be assumed by the gateway/browser roles. Positive local
results require this explicit fixture configuration; they do not prove provider
or hosted compatibility.

NX-011 hosted setup must obtain a separately reviewed provider-owner provisioning
decision for narrowly scoped policies and the necessary grant authority, including
`UPDATE(id)` required for locking. The pinned provider RLS migration grants
`postgres` SELECT with grant option; it does not establish UPDATE grant authority.
Product migrations never create/alter provider tables or policies, and this work
does not weaken the helper with BYPASSRLS or provider-role membership. Hosted
OAuth, provider-upgrade compatibility and actual deployment remain untested.

Grant writers lock the connection parent before association rows and retain that
lock through revision/grant-version commit. The defensive association trigger
uses NOWAIT because a raw DELETE/UPDATE may already hold a child row; it raises
`55P03` rather than waiting in reverse lock order. The adapter may retry an entire
transaction under its idempotency policy, never a partial grant change.

Import preview body replacement is outside the gateway's privileges: `next_gateway`
has no DELETE on `import_sessions`, and preview workspace/ID cannot be changed in
any state. This prevents DELETE/reinsert and move/reinsert from restoring an
invalidated blob. The gateway retains whole-payload clearing through UPDATE.
Physical deletion of an import-session body requires a separately privileged purge
transaction that also sets the permitted lifetime `entities.purged_at` state;
existing deferred body/purge checks remain enforced. A production purge executor
and its narrowly scoped privileges are later operations work, not provided here.
