# Decision register

Record decision ID, status, date, owner, rationale, alternatives and evidence whenever these change. Changes to scope/dependencies require catalog reconciliation, not only editing this file.

| ID | Status | Decision / question | Resolution owner |
|---|---|---|---|
| D-001 | Accepted direction | Remove Markdown as runtime task authority; retain non-destructive legacy import | Product owner |
| D-002 | Accepted direction | Next is a task/work coordination application integrated with assistants | Product owner |
| D-003 | Accepted product choice 2026-11-04 | Supabase PostgreSQL authority, native SQLite/GRDB and durable outbox | User; NX-005 reviewed contract |
| D-004 | Accepted product choice 2026-11-04 | TypeScript/Deno Edge API; server-only private domain DB access; existing GitHub Pages callback/consent shell | User; NX-005/010/011/020 |
| D-005 | Accepted product choice 2026-11-04 | One authorized revision/idempotency/atomic-receipt boundary across native, assistant and automation writers | User; NX-005 |
| D-006 | Requires experiment | Which provider supports interactive writes, scheduled execution and required approvals on target accounts? | NX-002/003/004 |
| D-007 | Proposed release scope | First pilot gates on ChatGPT; other providers independently labeled beta/blocked | Product owner after spikes |
| D-008 | Accepted product choice 2026-11-04 | Supabase Auth, Apple native/web same user, one personal workspace; Keychain; explicit project-scoped application grants and immediate revocation | User; NX-005/011 |
| D-009 | Accepted product choice 2026-11-04 | Single-task routine connector writes auto; destructive/multi-task/protected changes reviewed; owner corrections remain protected until explicit owner re-enable | User; NX-005/014/043 |
| D-010 | Accepted baseline policy 2026-11-04 | One schedule owner per connection, three local windows; gap first valid/fold earlier; missed runs recorded without duplicate catch-up | User; NX-005/040; provider verification remains NX-002/003/004 |
| D-011 | Accepted product choice 2026-11-04 | Trash30days then content purge; minimal tombstones/receipts account lifetime; history/sync90days then snapshot; purge-safe export/restore/account deletion | User; NX-005/051 |
| D-012 | Accepted process | Coordination branch claims, reservations, events and review gates verified in NX-000 | NX-000 |
| D-013 | Open | Pilot cohort, measurable targets, supported OS versions, API budget and release owner | NX-005/052 |
| D-014 | Accepted product choice 2026-11-04 | Explicit series/occurrence identities; default one occurrence; explicit future-uncompleted edit; month-end clamp; DST gap first valid/fold earlier; legacy remains unlinked | User; NX-005/024 |

## Decision entry template

- ID and title:
- Status: proposed / accepted / superseded
- Date and accountable owner:
- Problem and constraints:
- Chosen behavior:
- Alternatives and tradeoffs:
- Supporting experiment / PR / exact commit:
- Tasks and contracts affected:
- Reversal / migration implications:

## Contract selection record — 2026-11-04

The user selected the architecture and policies above after reviewing the original partial draft. [The complete NX-005 candidate](contracts/DECISION-DRAFT.md) records boundaries, exact defaults and primary documentation. Selection is not a claim of configured hosted services. Coordinator review, integration and the live acceptance event still gate implementation dependencies. Pilot metrics and release authorization remain D-013/NX-052 work.
