import {
  type AuthorizedAccess,
  type AuthTransaction,
  AuthorizationError,
} from "./auth.ts";
import { DomainError, invalid } from "./domain_error.ts";
import {
  payloadHash,
  type Json,
  type ObjectValue,
  validateSchema,
} from "./mutation_json.ts";
import { PostgresAuthTransaction } from "./postgres_auth.ts";
import { TaskMutationEngine } from "./task_mutations.ts";
import {
  evaluateConnectionHealth,
  isValidIanaTimeZone,
  type RunSchedule,
} from "./schedule_policy.ts";

const DOMAIN_ID = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$/;

function jsonResponse(data: unknown, status = 200, headers: HeadersInit = {}): Response {
  return Response.json(data, {
    status,
    headers: {
      "Cache-Control": "no-store",
      "Content-Type": "application/json",
      ...headers,
    },
  });
}

function formatRun(r: Record<string, unknown>): ObjectValue {
  return {
    id: String(r.id),
    workspaceId: String(r.workspace_id),
    revision: Number(r.revision),
    createdAt: r.created_at instanceof Date ? r.created_at.toISOString() : String(r.created_at),
    updatedAt: r.updated_at instanceof Date ? r.updated_at.toISOString() : String(r.updated_at),
    deletedAt: r.deleted_at ? (r.deleted_at instanceof Date ? r.deleted_at.toISOString() : String(r.deleted_at)) : null,
    connectionId: String(r.connection_id),
    occurrenceKey: String(r.occurrence_key),
    scheduledFor: r.scheduled_for ? (r.scheduled_for instanceof Date ? r.scheduled_for.toISOString() : String(r.scheduled_for)) : null,
    startedAt: r.started_at ? (r.started_at instanceof Date ? r.started_at.toISOString() : String(r.started_at)) : null,
    finishedAt: r.finished_at ? (r.finished_at instanceof Date ? r.finished_at.toISOString() : String(r.finished_at)) : null,
    status: String(r.status),
    effectPlanId: r.effect_plan_id ? String(r.effect_plan_id) : null,
    counts: {
      observed: Number(r.observed ?? 0),
      applied: Number(r.applied ?? 0),
      proposed: Number(r.proposed ?? 0),
      rejected: Number(r.rejected ?? 0),
    },
    errorCode: r.error_code ? String(r.error_code) : null,
    sourceHealth: String(r.source_health ?? "unknown"),
  };
}

export async function handleStartRun(
  body: ObjectValue,
  access: AuthorizedAccess,
  tx: PostgresAuthTransaction,
): Promise<{ status: number; body: ObjectValue }> {
  if (!access.capabilities.includes("routine_write")) throw new AuthorizationError("forbidden", 403);
  validateSchema(body, "StartRunData");
  if (body.expectedRevision !== 0) invalid();

  const connectionId = String(body.connectionId);
  if (access.actorKind === "connector" && connectionId !== access.connectionId) {
    throw new AuthorizationError("forbidden", 403);
  }

  // Verify connection exists and is active
  const connRows = await tx.sql`
    SELECT * FROM next_private.connections
    WHERE workspace_id = ${access.workspaceId} AND id = ${connectionId}
      AND status = 'active' AND revoked_at IS NULL FOR UPDATE
  `;
  if (!connRows.length) {
    throw new AuthorizationError("forbidden", 403);
  }

  const occurrenceKey = String(body.occurrenceKey);
  const runId = String(body.runId);
  const hash = await payloadHash(body);

  const engine = new TaskMutationEngine(tx, access);

  // Idempotency check by (workspace_id, connection_id, occurrence_key)
  const existingRuns = await tx.sql`
    SELECT r.*, e.revision, e.created_at, e.updated_at, e.deleted_at
    FROM next_private.sync_runs r
    JOIN next_private.entities e USING(workspace_id, id)
    WHERE r.workspace_id = ${access.workspaceId}
      AND r.connection_id = ${connectionId}
      AND r.occurrence_key = ${occurrenceKey}
  `;

  if (existingRuns.length > 0) {
    const existing = existingRuns[0];
    if (String(existing.id) !== runId) {
      throw new DomainError(409, {
        code: "idempotency_payload_mismatch",
        mutationId: body.mutationId,
        entityId: runId,
        message: "Occurrence key already bound to a different run ID",
        retryable: false,
      });
    }
    const receipt = await engine.readReceipt(String(body.mutationId), access.actorId);
    if (!receipt || receipt.action !== "start_run" || receipt.entityId !== runId || receipt.payloadSha256 !== hash) {
      throw new DomainError(409, { code: "idempotency_payload_mismatch", mutationId: body.mutationId });
    }
    return { status: 200, body: { record: formatRun(existing), receipt } };
  }

  // Verify runId entity not already used
  const existingEntity = await tx.sql`
    SELECT id FROM next_private.entities WHERE workspace_id = ${access.workspaceId} AND id = ${runId}
  `;
  if (existingEntity.length > 0) {
    throw new DomainError(409, {
      code: "entity_id_conflict",
      mutationId: body.mutationId,
      entityId: runId,
      message: "Run ID already reserved",
      retryable: false,
    });
  }

  const nowIso = new Date().toISOString();

  // Insert entity
  await tx.sql`
    INSERT INTO next_private.entities(workspace_id, id, entity_type, revision, created_at, updated_at)
    VALUES (${access.workspaceId}, ${runId}, 'run', 1, ${nowIso}::timestamptz, ${nowIso}::timestamptz)
  `;

  // Insert sync_runs
  await tx.sql`
    INSERT INTO next_private.sync_runs(
      workspace_id, id, connection_id, occurrence_key, scheduled_for,
      started_at, status, effect_plan_id, observed, applied, proposed, rejected,
      error_code, source_health
    ) VALUES (
      ${access.workspaceId}, ${runId}, ${connectionId}, ${occurrenceKey},
      ${body.scheduledFor ? String(body.scheduledFor) : null}::timestamptz,
      ${nowIso}::timestamptz, 'running', NULL, 0, 0, 0, 0,
      NULL, 'healthy'
    )
  `;

  // Advance connection lastAttemptedAt (Dual Timestamp)
  await tx.sql`
    UPDATE next_private.connections
    SET schedule = jsonb_set(
      coalesce(schedule, '{}'::jsonb),
      '{lastAttemptedAt}',
      to_jsonb(${nowIso}::text)
    )
    WHERE workspace_id = ${access.workspaceId} AND id = ${connectionId}
  `;

  const record = formatRun({
    id: runId,
    workspace_id: access.workspaceId,
    revision: 1,
    created_at: nowIso,
    updated_at: nowIso,
    deleted_at: null,
    connection_id: connectionId,
    occurrence_key: occurrenceKey,
    scheduled_for: body.scheduledFor ? String(body.scheduledFor) : null,
    started_at: nowIso,
    finished_at: null,
    status: "running",
    effect_plan_id: null,
    observed: 0,
    applied: 0,
    proposed: 0,
    rejected: 0,
    error_code: null,
    source_health: "healthy",
  });

  const [sequence] = await tx.sql`SELECT next_private.allocate_sequence(${access.workspaceId}) AS value`;
  const changeId = crypto.randomUUID();
  await tx.sql`
    INSERT INTO next_private.change_events
      (workspace_id, change_id, sequence, entity_id, revision, kind, record, committed_at, expires_at)
    VALUES (
      ${access.workspaceId}, ${changeId}, ${sequence.value}, ${runId}, 1, 'upsert',
      ${tx.sql.json(record)}, ${nowIso}::timestamptz, ${nowIso}::timestamptz + interval '2160 hours'
    )
  `;
  const receiptId = crypto.randomUUID();
  await tx.sql`
    INSERT INTO next_private.mutation_receipts
      (workspace_id, principal_id, mutation_id, receipt_id, actor_id, action, entity_id, entity_type,
       before_revision, after_revision, change_id, sequence, committed_at, payload_sha256)
    VALUES (
      ${access.workspaceId}, ${access.actorId}, ${String(body.mutationId)}, ${receiptId}, ${access.actorId},
      'start_run', ${runId}, 'run', 0, 1, ${changeId}, ${sequence.value}, ${nowIso}::timestamptz, ${hash}
    )
  `;

  const receipt = (await engine.readReceipt(String(body.mutationId), access.actorId))!;
  return { status: 200, body: { record, receipt } };
}

export async function handleReportRunOutcome(
  runId: string,
  body: ObjectValue,
  access: AuthorizedAccess,
  tx: PostgresAuthTransaction,
): Promise<{ status: number; body: ObjectValue }> {
  if (!access.capabilities.includes("routine_write")) throw new AuthorizationError("forbidden", 403);
  validateSchema(body, "RunOutcomeData");

  const hash = await payloadHash({ runId, ...body });
  const engine = new TaskMutationEngine(tx, access);
  const replay = await engine.readReceipt(String(body.mutationId), access.actorId);
  // Load run
  const runRows = await tx.sql`
    SELECT r.*, e.revision, e.created_at, e.updated_at, e.deleted_at
    FROM next_private.sync_runs r
    JOIN next_private.entities e USING(workspace_id, id)
    WHERE r.workspace_id = ${access.workspaceId} AND r.id = ${runId}
      AND e.deleted_at IS NULL FOR UPDATE
  `;
  if (!runRows.length) {
    throw new DomainError(404, {
      code: "not_found",
      mutationId: body.mutationId,
      entityId: runId,
      message: "Run not found",
      retryable: false,
    });
  }
  const run = runRows[0];

  // Connector scope check
  if (access.actorKind === "connector" && run.connection_id !== access.connectionId) {
    throw new AuthorizationError("forbidden", 403);
  }

  if (replay) {
    if (replay.action !== "report_run_outcome" || replay.entityId !== runId || replay.payloadSha256 !== hash) {
      throw new DomainError(409, { code: "idempotency_payload_mismatch", mutationId: body.mutationId });
    }
    return { status: 200, body: { record: formatRun(run), receipt: replay } };
  }

  // Concurrency check
  if (Number(body.expectedRevision) !== Number(run.revision)) {
    throw new DomainError(409, {
      code: "revision_conflict",
      mutationId: body.mutationId,
      entityId: runId,
      expectedRevision: Number(body.expectedRevision),
      currentRevision: Number(run.revision),
      message: "Base revision mismatch",
      retryable: false,
    });
  }

  // Derive counts
  const receiptIds = (body.receiptIds as string[]) ?? [];
  const plans = await tx.sql`SELECT id FROM next_private.effect_plans
    WHERE workspace_id=${access.workspaceId} AND connection_id=${String(run.connection_id)} AND run_id=${runId}`;
  if (body.effectPlanId && !plans.some((plan) => plan.id === body.effectPlanId)) invalid("invalid_effect_plan");
  const effects = await tx.sql`SELECT r.receipt_id FROM next_private.effect_plans plan
    JOIN next_private.plan_effect_receipts link ON link.workspace_id=plan.workspace_id AND link.plan_id=plan.id
    JOIN next_private.mutation_receipts r ON r.workspace_id=link.workspace_id AND r.principal_id=link.principal_id AND r.mutation_id=link.mutation_id
    WHERE plan.workspace_id=${access.workspaceId} AND plan.connection_id=${String(run.connection_id)} AND plan.run_id=${runId}`;
  if (receiptIds.some((id) => !effects.some((r) => r.receipt_id === id))) invalid("invalid_run_receipt");
  const decisions = await tx.sql`SELECT p.status FROM next_private.proposals p
    JOIN next_private.effect_plans plan ON plan.workspace_id=p.workspace_id AND plan.id=p.plan_id
    WHERE plan.workspace_id=${access.workspaceId} AND plan.connection_id=${String(run.connection_id)} AND plan.run_id=${runId}`;
  const applied = effects.length, proposed = decisions.length;
  const rejected = decisions.filter((row) => row.status === "rejected").length;
  const status = String(body.status);
  const observed = applied + proposed;
  const nowIso = new Date().toISOString();
  const nextRevision = Number(run.revision) + 1;

  // Update entity revision
  await tx.sql`
    UPDATE next_private.entities
    SET revision = ${nextRevision}, updated_at = ${nowIso}::timestamptz
    WHERE workspace_id = ${access.workspaceId} AND id = ${runId}
  `;

  // Update sync_runs
  await tx.sql`
    UPDATE next_private.sync_runs
    SET status = ${status},
        finished_at = ${nowIso}::timestamptz,
        effect_plan_id = ${body.effectPlanId ? String(body.effectPlanId) : null},
        error_code = ${body.errorCode ? String(body.errorCode) : null},
        source_health = ${String(body.sourceHealth ?? "healthy")},
        observed = ${observed},
        applied = ${applied},
        proposed = ${proposed},
        rejected = ${rejected}
    WHERE workspace_id = ${access.workspaceId} AND id = ${runId}
  `;

  // DUAL TIMESTAMPS (AC4):
  // Update lastSuccessfulAt ONLY if status is 'succeeded'
  if (status === "succeeded") {
    await tx.sql`
      UPDATE next_private.connections
      SET schedule = jsonb_set(
        coalesce(schedule, '{}'::jsonb),
        '{lastSuccessfulAt}',
        to_jsonb(${nowIso}::text)
      )
      WHERE workspace_id = ${access.workspaceId} AND id = ${run.connection_id}
    `;
  }

  const updatedRunRows = await tx.sql`
    SELECT r.*, e.revision, e.created_at, e.updated_at, e.deleted_at
    FROM next_private.sync_runs r
    JOIN next_private.entities e USING(workspace_id, id)
    WHERE r.workspace_id = ${access.workspaceId} AND r.id = ${runId}
  `;
  const record = formatRun(updatedRunRows[0]);

  const [sequence] = await tx.sql`SELECT next_private.allocate_sequence(${access.workspaceId}) AS value`;
  const changeId = crypto.randomUUID();
  await tx.sql`
    INSERT INTO next_private.change_events
      (workspace_id, change_id, sequence, entity_id, revision, kind, record, committed_at, expires_at)
    VALUES (
      ${access.workspaceId}, ${changeId}, ${sequence.value}, ${runId}, ${nextRevision}, 'upsert',
      ${tx.sql.json(record)}, ${nowIso}::timestamptz, ${nowIso}::timestamptz + interval '2160 hours'
    )
  `;
  const receiptId = crypto.randomUUID();
  await tx.sql`
    INSERT INTO next_private.mutation_receipts
      (workspace_id, principal_id, mutation_id, receipt_id, actor_id, action, entity_id, entity_type,
       before_revision, after_revision, change_id, sequence, committed_at, payload_sha256)
    VALUES (
      ${access.workspaceId}, ${access.actorId}, ${String(body.mutationId)}, ${receiptId}, ${access.actorId},
      'report_run_outcome', ${runId}, 'run', ${Number(run.revision)}, ${nextRevision}, ${changeId},
      ${sequence.value}, ${nowIso}::timestamptz, ${hash}
    )
  `;

  const receipt = (await engine.readReceipt(String(body.mutationId), access.actorId))!;
  const httpStatus = status === "awaiting_approval" ? 202 : 200;
  return { status: httpStatus, body: { record, receipt } };
}

export async function handleListRuns(
  request: Request,
  access: AuthorizedAccess,
  tx: AuthTransaction,
): Promise<Response> {
  if (!(tx instanceof PostgresAuthTransaction)) {
    throw new AuthorizationError("authorization_unavailable", 503);
  }
  const url = new URL(request.url);
  const requestedWorkspaceId = url.searchParams.get("workspaceId");
  if (!requestedWorkspaceId || !DOMAIN_ID.test(requestedWorkspaceId)) {
    throw new AuthorizationError("invalid_request", 400);
  }
  if (requestedWorkspaceId !== access.workspaceId) {
    throw new AuthorizationError("forbidden", 403);
  }

  const connectionIdParam = url.searchParams.get("connectionId");
  if (connectionIdParam && !DOMAIN_ID.test(connectionIdParam)) {
    throw new AuthorizationError("invalid_request", 400);
  }

  if (access.actorKind === "connector") {
    if (connectionIdParam && connectionIdParam !== access.connectionId) {
      throw new AuthorizationError("forbidden", 403);
    }
  }

  const effectiveConnectionId = access.actorKind === "connector"
    ? access.connectionId
    : (connectionIdParam ?? null);

  const limitParam = url.searchParams.get("limit");
  let limit = 100;
  if (limitParam !== null) {
    limit = Number(limitParam);
    if (!Number.isSafeInteger(limit) || limit < 1 || limit > 500) {
      throw new AuthorizationError("invalid_request", 400);
    }
  }
  const pageToken = url.searchParams.get("pageToken");

  const rows = await tx.sql`
    SELECT jsonb_build_object(
      'id', e.id,
      'workspaceId', e.workspace_id,
      'revision', e.revision,
      'createdAt', e.created_at,
      'updatedAt', e.updated_at,
      'deletedAt', e.deleted_at,
      'connectionId', t.connection_id,
      'occurrenceKey', t.occurrence_key,
      'scheduledFor', t.scheduled_for,
      'startedAt', t.started_at,
      'finishedAt', t.finished_at,
      'status', t.status,
      'effectPlanId', t.effect_plan_id,
      'counts', jsonb_build_object('observed', t.observed, 'applied', t.applied, 'proposed', t.proposed, 'rejected', t.rejected),
      'errorCode', t.error_code,
      'sourceHealth', t.source_health
    ) AS item, e.id AS cursor_id
    FROM next_private.sync_runs t
    JOIN next_private.entities e USING(workspace_id, id)
    WHERE t.workspace_id = ${access.workspaceId}
      AND e.deleted_at IS NULL
      AND e.purged_at IS NULL
      ${effectiveConnectionId ? tx.sql`AND t.connection_id = ${effectiveConnectionId}` : tx.sql``}
      ${pageToken ? tx.sql`AND e.id > ${pageToken}` : tx.sql``}
    ORDER BY e.id ASC
    LIMIT ${limit + 1}
  `;

  const hasMore = rows.length > limit;
  const items = (hasMore ? rows.slice(0, limit) : rows).map((r) => r.item);
  const nextPageToken = hasMore ? String(items[items.length - 1].id) : null;

  return jsonResponse({ items, nextPageToken }, 200);
}

export async function handleGetRun(
  request: Request,
  access: AuthorizedAccess,
  tx: AuthTransaction,
  runId: string,
): Promise<Response> {
  if (!(tx instanceof PostgresAuthTransaction)) {
    throw new AuthorizationError("authorization_unavailable", 503);
  }
  const url = new URL(request.url);
  const requestedWorkspaceId = url.searchParams.get("workspaceId");
  if (!requestedWorkspaceId || !DOMAIN_ID.test(requestedWorkspaceId)) {
    throw new AuthorizationError("invalid_request", 400);
  }
  if (requestedWorkspaceId !== access.workspaceId) {
    throw new AuthorizationError("forbidden", 403);
  }

  const rows = await tx.sql`
    SELECT jsonb_build_object(
      'id', e.id,
      'workspaceId', e.workspace_id,
      'revision', e.revision,
      'createdAt', e.created_at,
      'updatedAt', e.updated_at,
      'deletedAt', e.deleted_at,
      'connectionId', t.connection_id,
      'occurrenceKey', t.occurrence_key,
      'scheduledFor', t.scheduled_for,
      'startedAt', t.started_at,
      'finishedAt', t.finished_at,
      'status', t.status,
      'effectPlanId', t.effect_plan_id,
      'counts', jsonb_build_object('observed', t.observed, 'applied', t.applied, 'proposed', t.proposed, 'rejected', t.rejected),
      'errorCode', t.error_code,
      'sourceHealth', t.source_health
    ) AS item, t.connection_id
    FROM next_private.sync_runs t
    JOIN next_private.entities e USING(workspace_id, id)
    WHERE t.workspace_id = ${access.workspaceId}
      AND t.id = ${runId}
      AND e.deleted_at IS NULL
      AND e.purged_at IS NULL
  `;

  if (!rows.length) {
    throw new AuthorizationError("not_found", 404);
  }

  if (access.actorKind === "connector" && rows[0].connection_id !== access.connectionId) {
    throw new AuthorizationError("forbidden", 403);
  }

  return jsonResponse(rows[0].item, 200);
}

export function formatConnection(c: Record<string, unknown>, grantProjects: string[] = []): ObjectValue {
  const grant = c.grant && typeof c.grant === "object" ? (c.grant as Record<string, unknown>) : null;
  const grantProjectsFromObj = grant && typeof grant.projects === "object" && grant.projects !== null && Array.isArray((grant.projects as Record<string, unknown>).projectIds)
    ? ((grant.projects as Record<string, unknown>).projectIds as string[])
    : [];
  const sched = c.schedule && typeof c.schedule === "object" ? (c.schedule as Record<string, unknown>) : null;
  return {
    id: String(c.id),
    workspaceId: String(c.workspace_id ?? c.workspaceId),
    revision: Number(c.revision),
    createdAt: c.created_at instanceof Date ? c.created_at.toISOString() : String(c.created_at ?? c.createdAt),
    updatedAt: c.updated_at instanceof Date ? c.updated_at.toISOString() : String(c.updated_at ?? c.updatedAt),
    deletedAt: c.deleted_at ? (c.deleted_at instanceof Date ? c.deleted_at.toISOString() : String(c.deleted_at)) : null,
    provider: String(c.provider),
    clientId: String(c.client_id ?? c.clientId),
    grant: {
      capabilities: (c.capabilities ?? grant?.capabilities ?? []) as string[],
      projects: {
        projectIds: grantProjects.length > 0 ? grantProjects : (c.projectIds as string[] ?? grantProjectsFromObj),
        includeInbox: Boolean(c.include_inbox ?? c.includeInbox ?? (grant?.projects as Record<string, unknown>)?.includeInbox),
      },
    },
    grantVersion: Number(c.grant_version ?? c.grantVersion),
    status: String(c.status),
    revokedAt: c.revoked_at ? (c.revoked_at instanceof Date ? c.revoked_at.toISOString() : String(c.revoked_at)) : null,
    schedule: sched ? {
      owner: String(sched.owner),
      timeZoneId: String(sched.timeZoneId),
      localWindows: (sched.localWindows as string[]) ?? [],
      enabled: Boolean(sched.enabled),
      missedRunPolicy: String(sched.missedRunPolicy ?? "record_missed_no_catchup_after_next_window"),
    } : null,
  };
}

export async function handleConfigureRunSchedule(
  request: Request,
  access: AuthorizedAccess,
  tx: AuthTransaction,
  connectionId: string,
): Promise<Response> {
  if (!(tx instanceof PostgresAuthTransaction)) {
    throw new AuthorizationError("authorization_unavailable", 503);
  }
  if (access.actorKind !== "owner") {
    throw new AuthorizationError("owner_required", 403);
  }
  if (!DOMAIN_ID.test(connectionId)) {
    throw new AuthorizationError("invalid_request", 400);
  }

  let bodyRaw: unknown;
  try {
    bodyRaw = await request.json();
  } catch {
    throw new DomainError(400, {
      code: "invalid_request",
      message: "Malformed JSON body",
      retryable: false,
    });
  }

  const body = validateSchema(bodyRaw as Json, "ConfigureScheduleData");
  const sched = body.schedule as Record<string, unknown>;

  // Verify IANA timezone
  if (!isValidIanaTimeZone(String(sched.timeZoneId))) {
    throw new DomainError(400, {
      code: "invalid_request",
      message: `Invalid IANA timezone: ${sched.timeZoneId}`,
      retryable: false,
    });
  }

  const engine = new TaskMutationEngine(tx, access);
  const replay = await engine.readReceipt(String(body.mutationId), access.actorId);

  // Load connection with lock
  const connRows = await tx.sql`
    SELECT c.*, e.revision, e.created_at, e.updated_at, e.deleted_at
    FROM next_private.connections c
    JOIN next_private.entities e USING(workspace_id, id)
    WHERE c.workspace_id = ${access.workspaceId}
      AND c.id = ${connectionId}
      AND e.deleted_at IS NULL
      AND e.purged_at IS NULL
    FOR UPDATE
  `;

  if (!connRows.length) {
    throw new DomainError(404, {
      code: "not_found",
      mutationId: body.mutationId,
      entityId: connectionId,
      message: "Connection not found",
      retryable: false,
    });
  }

  const conn = connRows[0];
  const currentRevision = Number(conn.revision);
  const expectedRevision = Number(body.expectedConnectionRevision);

  if (replay) {
    const projRows = await tx.sql`
      SELECT project_id FROM next_private.connection_projects
      WHERE workspace_id = ${access.workspaceId} AND connection_id = ${connectionId}
      ORDER BY project_id
    `;
    const grantProjects = projRows.map((p) => String(p.project_id));
    return jsonResponse({
      record: formatConnection(conn, grantProjects),
      receipt: replay,
    }, 200);
  }

  if (expectedRevision !== currentRevision) {
    throw new DomainError(409, {
      code: "revision_conflict",
      mutationId: body.mutationId,
      entityId: connectionId,
      expectedRevision,
      currentRevision,
      message: "Connection revision mismatch",
      retryable: false,
    });
  }

  const nowIso = new Date().toISOString();
  const nextRevision = currentRevision + 1;

  // Preserve existing lastAttemptedAt and lastSuccessfulAt if present in DB
  const existingSchedule = (conn.schedule && typeof conn.schedule === "object") ? conn.schedule : {};
  const mergedSchedule = {
    ...sched,
    lastAttemptedAt: existingSchedule.lastAttemptedAt ?? null,
    lastSuccessfulAt: existingSchedule.lastSuccessfulAt ?? null,
  };

  // Update entity revision
  await tx.sql`
    UPDATE next_private.entities
    SET revision = ${nextRevision}, updated_at = ${nowIso}::timestamptz
    WHERE workspace_id = ${access.workspaceId} AND id = ${connectionId}
  `;

  // Update connections table
  await tx.sql`
    UPDATE next_private.connections
    SET schedule = ${tx.sql.json(mergedSchedule)}
    WHERE workspace_id = ${access.workspaceId} AND id = ${connectionId}
  `;

  const projRows = await tx.sql`
    SELECT project_id FROM next_private.connection_projects
    WHERE workspace_id = ${access.workspaceId} AND connection_id = ${connectionId}
    ORDER BY project_id
  `;
  const grantProjects = projRows.map((p) => String(p.project_id));

  const updatedConnRows = await tx.sql`
    SELECT c.*, e.revision, e.created_at, e.updated_at, e.deleted_at
    FROM next_private.connections c
    JOIN next_private.entities e USING(workspace_id, id)
    WHERE c.workspace_id = ${access.workspaceId} AND c.id = ${connectionId}
  `;
  const record = formatConnection(updatedConnRows[0], grantProjects);

  const [sequence] = await tx.sql`SELECT next_private.allocate_sequence(${access.workspaceId}) AS value`;
  const changeId = crypto.randomUUID();
  await tx.sql`
    INSERT INTO next_private.change_events
      (workspace_id, change_id, sequence, entity_id, revision, kind, record, committed_at, expires_at)
    VALUES (
      ${access.workspaceId}, ${changeId}, ${sequence.value}, ${connectionId}, ${nextRevision}, 'upsert',
      ${tx.sql.json(record)}, ${nowIso}::timestamptz, ${nowIso}::timestamptz + interval '2160 hours'
    )
  `;

  const receiptId = crypto.randomUUID();
  const hash = await payloadHash({ connectionId, ...body });
  await tx.sql`
    INSERT INTO next_private.mutation_receipts
      (workspace_id, principal_id, mutation_id, receipt_id, actor_id, action, entity_id, entity_type,
       before_revision, after_revision, change_id, sequence, committed_at, payload_sha256)
    VALUES (
      ${access.workspaceId}, ${access.actorId}, ${String(body.mutationId)}, ${receiptId}, ${access.actorId},
      'configure_run_schedule', ${connectionId}, 'connection', ${currentRevision}, ${nextRevision}, ${changeId},
      ${sequence.value}, ${nowIso}::timestamptz, ${hash}
    )
  `;

  const receipt = (await engine.readReceipt(String(body.mutationId), access.actorId))!;
  return jsonResponse({ record, receipt }, 200);
}

export async function handleGetConnection(
  request: Request,
  access: AuthorizedAccess,
  tx: AuthTransaction,
  connectionId: string,
): Promise<Response> {
  if (!(tx instanceof PostgresAuthTransaction)) {
    throw new AuthorizationError("authorization_unavailable", 503);
  }
  const url = new URL(request.url);
  const requestedWorkspaceId = url.searchParams.get("workspaceId");
  if (!requestedWorkspaceId || !DOMAIN_ID.test(requestedWorkspaceId)) {
    throw new AuthorizationError("invalid_request", 400);
  }
  if (requestedWorkspaceId !== access.workspaceId) {
    throw new AuthorizationError("forbidden", 403);
  }
  if (!DOMAIN_ID.test(connectionId)) {
    throw new AuthorizationError("invalid_request", 400);
  }
  if (access.actorKind === "connector" && access.connectionId !== connectionId) {
    throw new AuthorizationError("forbidden", 403);
  }

  const connRows = await tx.sql`
    SELECT c.*, e.revision, e.created_at, e.updated_at, e.deleted_at
    FROM next_private.connections c
    JOIN next_private.entities e USING(workspace_id, id)
    WHERE c.workspace_id = ${access.workspaceId}
      AND c.id = ${connectionId}
      AND e.deleted_at IS NULL
      AND e.purged_at IS NULL
  `;
  if (!connRows.length) {
    throw new AuthorizationError("not_found", 404);
  }

  const projRows = await tx.sql`
    SELECT project_id FROM next_private.connection_projects
    WHERE workspace_id = ${access.workspaceId} AND connection_id = ${connectionId}
    ORDER BY project_id
  `;
  const grantProjects = projRows.map((p) => String(p.project_id));
  return jsonResponse(formatConnection(connRows[0], grantProjects), 200);
}

export async function handleGetConnectionHealth(
  request: Request,
  access: AuthorizedAccess,
  tx: AuthTransaction,
  connectionId: string,
): Promise<Response> {
  if (!(tx instanceof PostgresAuthTransaction)) {
    throw new AuthorizationError("authorization_unavailable", 503);
  }
  const url = new URL(request.url);
  const requestedWorkspaceId = url.searchParams.get("workspaceId");
  if (!requestedWorkspaceId || !DOMAIN_ID.test(requestedWorkspaceId)) {
    throw new AuthorizationError("invalid_request", 400);
  }
  if (requestedWorkspaceId !== access.workspaceId) {
    throw new AuthorizationError("forbidden", 403);
  }
  if (!DOMAIN_ID.test(connectionId)) {
    throw new AuthorizationError("invalid_request", 400);
  }
  if (access.actorKind === "connector" && access.connectionId !== connectionId) {
    throw new AuthorizationError("forbidden", 403);
  }

  const connRows = await tx.sql`
    SELECT c.*, e.revision
    FROM next_private.connections c
    JOIN next_private.entities e USING(workspace_id, id)
    WHERE c.workspace_id = ${access.workspaceId}
      AND c.id = ${connectionId}
      AND e.deleted_at IS NULL
      AND e.purged_at IS NULL
  `;
  if (!connRows.length) {
    throw new AuthorizationError("not_found", 404);
  }

  const conn = connRows[0];
  const sched = (conn.schedule && typeof conn.schedule === "object") ? (conn.schedule as RunSchedule) : null;
  const lastAttemptedAt = sched?.lastAttemptedAt ? String(sched.lastAttemptedAt) : null;
  const lastSuccessfulAt = sched?.lastSuccessfulAt ? String(sched.lastSuccessfulAt) : null;

  const recentRunRows = await tx.sql`
    SELECT r.status, r.started_at, r.error_code
    FROM next_private.sync_runs r
    WHERE r.workspace_id = ${access.workspaceId}
      AND r.connection_id = ${connectionId}
    ORDER BY r.started_at DESC
    LIMIT 10
  `;

  const health = evaluateConnectionHealth(
    sched,
    lastAttemptedAt,
    lastSuccessfulAt,
    recentRunRows.map((r) => ({
      status: String(r.status),
      started_at: r.started_at ? String(r.started_at) : undefined,
      error_code: r.error_code ? String(r.error_code) : null,
    })),
  );

  return jsonResponse(health, 200);
}

