# NX-005 — Core contract decision draft

Status: **unaccepted partial draft, 2026-11-04**. This document proposes behavior for review; it does not freeze the contract, select a stack/authentication provider, or authorize implementation. Baseline: accepted [NX-001 inventory](../evidence/NX-001-INVENTORY.md) at main `36023a9`.

The [OpenAPI 3.1 draft](openapi.draft.json) and [examples](examples.draft.json) describe a small core slice, not the complete release API. PostgreSQL server authority and SQLite native persistence remain **proposed candidates** under D-003/D-004. No server URL, credentials, or running service exists.

## Proposed domain boundary

| Area | Proposed draft behavior |
|---|---|
| Identity | Task, project, work session, source reference, and recurrence rule have independent opaque stable IDs and revisions. Source position/hash/title never becomes runtime identity. Caller-chosen create IDs support durable offline identity. Workspace IDs select a context but convey no authorization. |
| Completion/import | Task status is one authoritative `open`/`completed` value. Import derives it from the V1 checkbox, preserving explicit-status mismatch, raw line, warnings, original marker, source hashes, and source-record mapping in importer-local evidence. Unknown historical completion time stays null. |
| Projects/notes | Stable project identity survives rename. Notes remain separate rich text; orphan ledgers and note-only checkboxes require reconciliation rather than silent loss. Hierarchy/order remaps to task IDs, not source rows. |
| Deadline/session | `Due` distinguishes a date-only deadline from an instant. A WorkSession owns a separate interval/identity. Imported wall time without reviewed zone/DST resolution remains explicitly unresolved, never fabricated into UTC. End-before-start, invalid zones and DST ambiguity require domain checks beyond JSON Schema. |
| Effort/provenance | Estimated and spent effort use seconds, with null meaning unknown. Preserve malformed/unknown legacy metadata in source artifacts. Do not execute the mutating V1 loader, sanitation or rollover on import sources. |
| Recurrence | An explicitly linked series has a rule ID and occurrence key. V1 occurrences have no persisted series link; import preserves `legacy_unlinked` recurrence evidence and does not group matching titles. Exception/edit-series policy remains open. |

The import mapping is a persisted source-record-to-domain-ID allocation. A repeated import reuses that reviewed mapping. Raw legacy UUID alone is insufficient because duplicates occur within and across files. Line/hash changes require reconciliation; this draft does not claim a deterministic importer implementation.

## Proposed mutation and sync behavior

All native, assistant, intent and automation writers eventually call one authorized mutation boundary. The draft illustrates task create/update/complete/reopen/delete and session create/delete. Create requires expected revision zero; changes to existing entities require the observed positive revision. Status, server timestamps, IDs and revisions cannot be patched through arbitrary fields. Missing patch fields mean unchanged; explicit null clears only nullable fields.

A successful logical mutation stores its revision, immutable receipt and ordered change event in one transaction. The idempotency scope is authenticated principal + authorized workspace + mutation ID. Structurally equal JSON payloads replay the original receipt without another write; object key order is irrelevant, while array order, explicit null, omitted fields and string content remain significant. Reusing an ID with changed action/entity/precondition/data is a conflict. Authorization is checked again on every retry before returning scoped information.

Revision conflict preserves the local draft and reports the current revision. Fetch current state and reconcile explicitly; a corrected logical operation gets a new mutation ID. Network retries after an uncertain response retain the original ID/payload. Tombstones are revisioned changes; stale updates cannot recreate deleted records. A native outbox is durable before acknowledging optimistic edits, and receipt application/outbox acknowledgement must be one local transaction.

Sync starts with a stable paginated snapshot. The final page supplies the changes cursor. Subsequent pages are ordered within the authorized workspace; apply a page and advance its cursor atomically. Cursor/snapshot expiry triggers a fresh snapshot while retaining unacknowledged outbox entries. Clients must process duplicate delivery idempotently and preserve tombstones. These are proposed requirements, not an implemented algorithm or tested recovery protocol.

## Decisions that still block freeze

- D-003/D-004: server database/hosting/framework, native persistence adapter, deployment and operating constraints. No stack is selected tonight.
- D-008: identity provider, tenant/membership model, object authorization, scopes, token lifecycle and revocation. The draft deliberately omits OpenAPI security mechanisms; **this is unresolved security, not an anonymous API**. Do not generate production clients or deploy it.
- D-009: permitted auto-apply writes, destructive approvals, proposal review and user-correction precedence.
- D-011: tombstone/cursor/snapshot/idempotency retention, export/deletion, backup and post-cutover rollback guarantees.
- Recurrence exceptions/series edits, zone changes, DST folds/gaps, cross-record/project deletion semantics, and bulk partial success.
- Complete schemas/endpoints for proposals, connections, runs, project CRUD, task listing/filtering and session edits. The small core slice is intentionally incomplete; it cannot be accepted as the full NX-005 deliverable.

Current native limits remain material: the baseline reproduced two XCTMemoryChecker runner crashes without establishing their cause, and NextTests currently does not support iOS Simulator. App/widget compilation and focused baseline tests do not replace those checks. ChatGPT endpoint/account/scheduled support remains unverified in [NX-002](../evidence/NX-002.md).

## Validation and next review

Install the pinned validation-only requirements into a disposable target, then run:

```bash
rtk proxy python3 -m pip install --target /private/tmp/next-v2-contract-validator -r planning/next-v2/contracts/requirements-validation.txt
rtk proxy env PYTHONPATH=/private/tmp/next-v2-contract-validator python3 -B tools/validate_next_v2_contract.py
```

The validator checks OpenAPI structure, every component schema, valid/invalid payloads, source-evidence hashes against accepted synthetic fixtures, and example consistency for identical retry, payload mismatch, stale revision, deletion replay and cursor expiry. It calls no endpoint. Passing results do not prove concurrency, authorization, database atomicity, recurrence correctness or native sync; those require implementation-level tests in later tasks.

Review this draft, resolve the open decisions, extend the missing contract surfaces, and accept the full authority/offline-conflict policy before NX-005 can be frozen. Preserve draft history and exact reviewed commits; do not change the coordination catalog to bypass that gate.
