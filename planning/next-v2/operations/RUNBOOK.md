# Next V2 Operations & Incident Recovery Runbook

Authoritative operating instructions, disaster recovery procedures, alert escalation routing, and cost management policies for Next V2.

---

## 1. Core Operating Invariants

1. **Relational Authority**: Hosted Supabase PostgreSQL is the runtime source of record; SQLite on client devices maintains a durable mutation outbox. Markdown is strictly an import/export format.
2. **Zero Credential Leaks**: Never log, commit, or persist tokens, OAuth client secrets, Apple `.p8` keys, or full chat transcripts.
3. **Decoupled Dual Timestamps**: Always distinguish `lastAttemptedAt` from `lastSuccessfulAt` in health monitoring and telemetry.
4. **Zero-Omission Deletion Invariant**: The absence of a task from external assistant summaries or queries never triggers deletion or completion. Only authenticated, explicit mutation commands (`delete_task`, `set_task_completion`) alter lifecycle states.

---

## 2. Data Retention & Tombstone Lifecycle (D-011)

Next V2 implements a tiered data retention policy governing trash, change logs, and snapshots:

| Data Class | Retention Window | Purge Trigger | Post-Purge State |
|---|---|---|---|
| **Soft-Deleted Tasks** (`deletedAt != null`) | **30 days (720 hours)** | Automatic retention worker | Content, notes, sessions, and proposal diffs purged; immutable minimal tombstone `(id, workspaceId, revision, deletedAt, purgedAt)` retained for account lifetime to prevent ID resurrection. |
| **Change Feed Events** (`next_private.change_events`) | **90 days** | Rolling timestamp cutoff | Rows older than 90 days pruned; cursors referencing pruned sequences receive HTTP 410 `cursor_expired`. |
| **Snapshot Leases** (`next_private.snapshot_leases`) | **24 hours** | Expiration timestamp | Snapshot lease invalidated; clients obtain a fresh lease. |
| **Mutation Receipts** (`next_private.mutation_receipts`) | **Account lifetime** | Retained | Minimal idempotency record (`mutationId`, `hash`, `outcome`, `revision`) retained to prevent duplicate operations. |

### Retention Purge Automation Script
```sql
-- Daily retention purge routine
DELETE FROM next_private.change_events
WHERE committed_at < now() - INTERVAL '90 days';

-- Invalidate expired snapshot leases
DELETE FROM next_private.snapshot_leases
WHERE expires_at < now();

-- Tombstone content scrub for tasks deleted > 30 days ago
UPDATE next_private.tasks
SET title = '[PURGED]',
    notes = '',
    links = '{}',
    tags = '{}'
WHERE id IN (
  SELECT id FROM next_private.entities
  WHERE entity_type = 'task'
    AND updated_at < now() - INTERVAL '30 days'
    AND content->>'status' = 'deleted'
);
```

---

## 3. Disaster Recovery & Point-in-Time Restore (PITR)

### Service Level Objectives
- **Recovery Time Objective (RTO)**: $\le 5$ minutes to restore database service.
- **Recovery Point Objective (RPO)**: $\le 1$ hour (covered by automated continuous WAL archiving and native client outbox gap replay).

### Step-by-Step Restoration Procedure

1. **Isolate Database Ingress**:
   - Temporarily route edge functions to return HTTP 503 `temporarily_unavailable` with `Retry-After: 30`.
2. **Execute Point-in-Time Restore**:
   ```bash
   # Restore logical backup or point-in-time archive to target recovery time T1
   psql -h $PGHOST -U postgres -d postgres -f /var/backups/next_v2_snapshot_$T1.sql
   ```
3. **Verify Database Integrity & Constraints**:
   ```sql
   -- Confirm schema version and entity count
   SELECT count(*) FROM next_private.entities;
   SELECT max(sequence) FROM next_private.change_events;
   ```
4. **Reopen Gateway Traffic**:
   - Re-enable Edge Function routing to resumed PostgreSQL database.

---

## 4. Native Outbox Gap Replay Reconciliation

When the server is restored to point $T_1$, all transactions committed between $T_1$ and disaster time $T_2$ are absent on the server. However, connected native clients retain these mutations in their durable local SQLite outbox.

### Automated Reconciliation Flow
```mermaid
sequenceDiagram
    participant Client as Native Client (SQLite)
    participant Gateway as Supabase Gateway
    participant DB as Restored PostgreSQL (T1)

    Client->>Gateway: GET /v2/changes?cursor=C_T2
    Gateway->>DB: Query changes at cursor C_T2
    DB-->>Gateway: 410 Gone (cursor sequence beyond restored high-water mark)
    Gateway-->>Client: HTTP 410 Gone (cursor_expired, snapshotRequired: true)
    
    Client->>Gateway: GET /v2/snapshot
    Gateway->>DB: Lease snapshot at restored T1
    DB-->>Gateway: Snapshot entities at T1
    Gateway-->>Client: 200 OK (Snapshot + fresh base cursor C_T1)
    
    Note over Client: Client reconciles local SQLite store with snapshot.<br/>Unconfirmed mutations (T1 -> T2) remain in outbox.
    
    loop Flush Queued Outbox Mutations
        Client->>Gateway: POST /v2/mutations (Mutation M_k, expectedRevision)
        Gateway->>DB: Execute mutation, advance sequence, write receipt
        DB-->>Gateway: 200 OK (applied)
        Gateway-->>Client: Receipt acknowledged
        Client->>Client: Mark outbox item committed
    end
```

**Outcome**: Zero lost acknowledged writes; client automatically bridges the recovery gap.

---

## 5. Connection & Credential Revocation Runbook

### Immediate Revocation Procedure
To revoke an assistant connector (e.g. compromised token, user disconnect, or scope breach):

```sql
UPDATE next_private.connections
SET status = 'revoked',
    revoked_at = clock_timestamp()
WHERE id = :connection_id;
```

**Verification**:
- Subsequent requests using any token associated with this connection are immediately rejected with HTTP 403 `grant_revoked`.
- Active database transactions check `connection.status == 'active'` and rollback if revoked.

### Sign in with Apple Key Rotation Schedule
- Apple `.p8` client secret JWTs expire after a maximum of 6 months (15,777,000 seconds).
- **Rotation Window**: 30 days before expiration.
- **Runbook**:
  1. Generate new client secret JWT using Apple private key.
  2. Test authentication against staging Supabase project.
  3. Update `SUPABASE_AUTH_APPLE_CLIENT_SECRET` secret in production Edge Function environment.
  4. Retire and archive prior secret.

---

## 6. Alert Classification & Owner Escalation Matrix

| Severity | Definition | Example Scenarios | Action / Routing | Escalation SLA |
|---|---|---|---|---|
| **P1 — Critical** | System-wide outage, database unavailable, or suspected data corruption. | Database connection pool exhausted; gateway returning 500/503 for all accounts; sync loop corrupting revisions. | Immediate page to primary maintainer (`HarshaMatta`). Switch gateway to maintenance mode. | $\le 15$ minutes |
| **P2 — Degraded** | Single connector failure, stale sync run (>24h), or elevated 409 conflict rate. | ChatGPT Actions webhook timeout; connection health badge degraded; token refresh failure. | Alert logged to telemetry; health status surfaces in Next UI reconciliation inbox; automated exponential retry. | $\le 4$ hours |
| **P3 — Warning** | Expected client errors, transient network drop, or isolated 400 schema validation failure. | Client attempts malformed tool arguments; stale cursor triggers snapshot fallback. | Redacted structured log recorded; non-paging; client recovers autonomously. | Next business day |

### On-Call Maintenance Routing
- **Primary Owner**: `HarshaMatta` (`HarshaMatta:gemini-nx051-incident-recovery`)
- **Repository Alert Channel**: GitHub Security & Issues (`HarshaMatta/projNext`)

---

## 7. Model Usage Accounting & Pilot Cost Ceiling

Next V2 maintains strict separation between **Direct API Model Usage** and **Host Subscription Usage**:

### Usage Categorization
1. **Host Subscription Usage** (Primary Path):
   - **ChatGPT Actions / MCP Connector**: LLM compute is paid by the user's personal ChatGPT Plus or Team subscription.
   - **Meta Muse Connector**: LLM compute is hosted by Meta.
   - **Cost to Next Infrastructure**: **\$0.00** model inference cost.
2. **Direct API Metered Usage** (Developer / Optional):
   - Dedicated direct API calls (e.g. custom Gemini API or Anthropic API keys).
   - Tracked with `modelTokens` (`promptTokens`, `completionTokens`, `costUsd`).

### Pilot Cost Ceiling (NX-052 Guardrails)
- **Model Inference Budget**: **\$0.00 / user** (leveraging host subscriptions).
- **Edge Functions & Database Rate Limits**:
  - API rate limit: **60 requests / minute per account**.
  - Scheduled sync frequency: **Maximum 3 windows / day** (e.g. morning, midday, evening).
  - Snapshot lease limit: **Maximum 5 leases / day per workspace**.
- **Run Duration Ceiling**: Automated timeout at **60 seconds** per sync run.
