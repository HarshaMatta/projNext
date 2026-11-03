# Decision register

Record decision ID, status, date, owner, rationale, alternatives and evidence whenever these change. Changes to scope/dependencies require catalog reconciliation, not only editing this file.

| ID | Status | Decision / question | Resolution owner |
|---|---|---|---|
| D-001 | Accepted direction | Remove Markdown as runtime task authority; retain non-destructive legacy import | Product owner |
| D-002 | Accepted direction | Next is a task/work coordination application integrated with assistants | Product owner |
| D-003 | Proposed architecture | Hosted relational authority with native local database and durable outbox | NX-005 |
| D-004 | Proposed architecture | PostgreSQL server and SQLite native baseline; choose concrete framework/hosting after baseline | NX-005 |
| D-005 | Proposed architecture | One mutation contract and receipts across native, assistants and automation | NX-005 |
| D-006 | Requires experiment | Which provider supports interactive writes, scheduled execution and required approvals on target accounts? | NX-002/003/004 |
| D-007 | Proposed release scope | First pilot gates on ChatGPT; other providers independently labeled beta/blocked | Product owner after spikes |
| D-008 | Open | Exact auth provider, tenant model, permission scopes and token lifecycle | NX-005/011 |
| D-009 | Open | Which writes may auto-apply and which require review? Define destructive action policy and correction precedence | NX-005/014/043 |
| D-010 | Open | Three daily windows, timezone/DST behavior, schedule owner per provider and missed-run policy | NX-040 |
| D-011 | Open | Data/backup/tombstone retention, export and account deletion behavior | NX-005/051 |
| D-012 | Proposed process | Dedicated coordination branch with expiring claims, resource reservations and append-only events | NX-000 |
| D-013 | Open | Pilot cohort, measurable targets, supported OS versions, API budget and release owner | NX-005/052 |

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
