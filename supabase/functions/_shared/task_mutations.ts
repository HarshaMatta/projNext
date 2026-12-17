import { AuthorizationError, type AuthorizedAccess } from "./auth.ts";
import { DomainError, invalid } from "./domain_error.ts";
import {
  type Json,
  object,
  type ObjectValue,
  payloadHash,
  validateMutation,
  validateSchema,
} from "./mutation_json.ts";
import { loadEffectiveConnectionScope, PostgresAuthTransaction } from "./postgres_auth.ts";
import { planningPatch, validateProjectDates } from "./project_planning.ts";

export interface MutationExtensions {
  projectDates?: { startDate?: string | null; targetDate?: string | null };
  remainingSeconds?: number | null;
}

type Row = Record<string, unknown>;
type Receipt = ObjectValue;
type Scope = string | null;
type Entry = {
  command: ObjectValue;
  before: ObjectValue | null;
  after: ObjectValue;
  fields: string[];
  executionId: string;
  entityType?: string;
  operationMutationId?: string;
  planning?: ObjectValue;
  taskRemainingSeconds?: number | null;
  payloadSha256?: string;
};
type Staged = { entries: Entry[]; scopes: Scope[]; reasons: string[] };
const FIELDS = [
  "title",
  "descriptionMarkdown",
  "status",
  "due",
  "priority",
  "estimateSeconds",
  "spentSeconds",
  "tags",
  "links",
  "projectId",
  "parentId",
  "sortKey",
  "recurrence",
  "sessionTiming",
];
const iso = (v: unknown): string | null =>
  v == null ? null : new Date(v as string).toISOString();
const nullable = (v: unknown): string | null => v == null ? null : String(v);
const distinct = <T>(values: T[]) => [...new Set(values)];
function denied(): never {
  throw new AuthorizationError("forbidden", 403);
}
function missing(): never {
  throw new DomainError(404, {
    code: "not_found",
    message: "Resource unavailable",
    retryable: false,
  });
}
function mismatch(id: Json): never {
  throw new DomainError(409, {
    code: "idempotency_payload_mismatch",
    mutationId: id,
    message: "Mutation ID already belongs to a different payload",
    retryable: false,
  });
}
function conflict(command: ObjectValue, current: number): never {
  throw new DomainError(409, {
    code: "revision_conflict",
    mutationId: command.mutationId,
    entityId: command.entityId,
    expectedRevision: command.expectedRevision,
    currentRevision: current,
    message: "Resource changed; fetch current state and reconcile",
    retryable: false,
  });
}

/** Runs only inside the verified auth transaction. No nested transactions or direct client SQL. */
export class TaskMutationEngine {
  readonly sql;
  readonly workspace: string;
  private timestamp = "";
  constructor(
    private tx: PostgresAuthTransaction,
    readonly access: AuthorizedAccess,
  ) {
    this.sql = tx.sql;
    this.workspace = access.workspaceId;
  }
  private async now(): Promise<string> {
    if (!this.timestamp) {
      const [row] = await this.sql`SELECT clock_timestamp() AS value`;
      this.timestamp = iso(row.value)!;
    }
    return this.timestamp;
  }
  private projectScope(project: Scope, access = this.access) {
    if (
      !access.projectScope.allOwned &&
      (project === null
        ? !access.projectScope.includeInbox
        : !access.projectScope.projectIds.includes(project))
    ) denied();
  }
  private authorizeScopes(scopes: Scope[], access = this.access) {
    for (const scope of distinct(scopes)) this.projectScope(scope, access);
  }
  private async entity(id: string): Promise<Row | null> {
    const rows = await this.sql`SELECT * FROM next_private.entities
      WHERE workspace_id=${this.workspace} AND id=${id}`;
    return rows[0] ?? null;
  }
  private async domain(id: string): Promise<ObjectValue | null> {
    const [row] = await this.sql`SELECT next_private.canonical_record(${id}) AS record`;
    return row?.record ?? null;
  }
  private async task(id: string): Promise<ObjectValue | null> {
    const rows = await this.sql`SELECT t.*, t.due_date::text AS due_date,
      e.revision,e.created_at,e.updated_at,e.deleted_at,e.purge_after
      FROM next_private.tasks t JOIN next_private.entities e USING(workspace_id,id)
      WHERE t.workspace_id=${this.workspace} AND t.id=${id} AND e.purged_at IS NULL`;
    if (!rows.length) return null;
    const t = rows[0];
    const states = await this
      .sql`SELECT field,last_writer_kind,last_mutation_id,protected,protected_at
      FROM next_private.field_states WHERE workspace_id=${this.workspace} AND task_id=${id} ORDER BY field`;
    const recurrence: Json = t.recurrence_kind === "linked"
      ? {
        kind: "linked",
        ruleId: t.rule_id,
        occurrenceKey: t.occurrence_key,
        occurrenceIndex: Number(t.occurrence_index),
      }
      : t.recurrence_kind === "legacy_unlinked"
      ? {
        kind: "legacy_unlinked",
        frequency: t.legacy_frequency,
        anchor: t.legacy_anchor,
        timeZoneId: t.legacy_time_zone_id,
      }
      : null;
    return {
      id: t.id,
      workspaceId: this.workspace,
      revision: Number(t.revision),
      createdAt: iso(t.created_at),
      updatedAt: iso(t.updated_at),
      deletedAt: iso(t.deleted_at),
      purgeAfter: iso(t.purge_after),
      projectId: t.project_id,
      parentId: t.parent_id,
      sortKey: t.sort_key,
      title: t.title,
      descriptionMarkdown: t.description_markdown,
      status: t.status,
      completedAt: iso(t.completed_at),
      due: t.due_kind === "date"
        ? { kind: "date", date: t.due_date }
        : t.due_kind === "instant"
        ? { kind: "instant", at: iso(t.due_at) }
        : null,
      priority: t.priority,
      estimateSeconds: t.estimate_seconds == null
        ? null
        : Number(t.estimate_seconds),
      spentSeconds: t.spent_seconds == null ? null : Number(t.spent_seconds),
      tags: t.tags,
      links: t.links,
      recurrence,
      fieldStates: states.map((f) => ({
        field: f.field,
        lastWriterKind: f.last_writer_kind,
        lastMutationId: f.last_mutation_id,
        protected: f.protected,
        protectedAt: iso(f.protected_at),
      })),
    };
  }
  private receipt(row: Row): Receipt {
    return {
      receiptId: String(row.receipt_id),
      mutationId: String(row.mutation_id),
      workspaceId: this.workspace,
      actorId: String(row.actor_id),
      action: String(row.action),
      entityType: String(row.entity_type),
      entityId: String(row.entity_id),
      beforeRevision: Number(row.before_revision),
      afterRevision: Number(row.after_revision),
      changeId: String(row.change_id),
      sequence: Number(row.sequence),
      committedAt: iso(row.committed_at),
      outcome: "applied",
      payloadSha256: String(row.payload_sha256),
    };
  }
  async readReceipt(
    id: string,
    principal = this.access.actorId,
  ): Promise<Receipt | null> {
    const rows = await this.sql`SELECT * FROM next_private.mutation_receipts
      WHERE workspace_id=${this.workspace} AND principal_id=${principal} AND mutation_id=${id}`;
    return rows.length ? this.receipt(rows[0]) : null;
  }
  private async currentTaskScope(id: string) {
    const current = await this.entity(id);
    if (!current) return;
    if (current.entity_type === "project") { this.projectScope(id); return; }
    if (current.entity_type === "work_session") {
      const [session] = await this.sql`SELECT task_id FROM next_private.work_sessions WHERE workspace_id=${this.workspace} AND id=${id}`;
      if (session) await this.currentTaskScope(String(session.task_id));
      return;
    }
    if (current.entity_type !== "task") return;
    if (current.scope_inbox) this.projectScope(null);
    const projects = await this
      .sql`SELECT project_id FROM next_private.entity_project_scopes
      WHERE workspace_id=${this.workspace} AND entity_id=${id}`;
    this.authorizeScopes(projects.map((r) => String(r.project_id)));
    const live = await this.task(id);
    if (live) this.projectScope(live.projectId as Scope);
    else if (!current.scope_inbox && !projects.length) denied();
  }
  async commandHash(command: ObjectValue, extensions?: MutationExtensions): Promise<string> {
    if (extensions && (extensions.projectDates || extensions.remainingSeconds !== undefined)) {
      return await payloadHash({ command, extensions: extensions as unknown as Json });
    }
    return await payloadHash(command);
  }
  private async replay(id: string, hash: string): Promise<Receipt | null> {
    const receipt = await this.readReceipt(id);
    if (!receipt) return null;
    // Always recheck retained authorization before exposing original minimal metadata.
    const scopes = await this
      .sql`SELECT project_id FROM next_private.mutation_receipt_scopes
      WHERE workspace_id=${this.workspace} AND principal_id=${this.access.actorId} AND mutation_id=${id}`;
    if (!scopes.length) denied(); // Legacy receipts without authoritative scope metadata fail closed.
    let isAssistantCreateProjectPlan = false;
    if (
      receipt.entityType === "project" &&
      receipt.action === "create_project" &&
      this.access.actorKind === "connector"
    ) {
      if (
        !this.access.canCreateProjects ||
        !(this.access.assistantProjectIds ?? []).includes(String(receipt.entityId))
      ) denied();
    } else if (
      receipt.entityType === "effect_plan" &&
      this.access.actorKind === "connector" &&
      scopes.length === 1 &&
      scopes[0].project_id === null
    ) {
      const [planRow] = await this.sql`SELECT effects FROM next_private.effect_plans
        WHERE workspace_id=${this.workspace} AND id=${String(receipt.entityId)}`;
      const effects = Array.isArray(planRow?.effects) ? planRow.effects : [];
      if (
        effects.length === 1 &&
        effects[0]?.action === "create_project" &&
        this.access.canCreateProjects &&
        (this.access.assistantProjectIds ?? []).includes(String(effects[0].entityId))
      ) {
        isAssistantCreateProjectPlan = true;
      } else {
        await this.authorizeScopes(scopes.map((r) => nullable(r.project_id)));
      }
    } else {
      await this.authorizeScopes(scopes.map((r) => nullable(r.project_id)));
    }
    if (receipt.entityType === "task") {
      await this.currentTaskScope(String(receipt.entityId));
    }
    if (
      !isAssistantCreateProjectPlan &&
      (receipt.entityType === "effect_plan" || receipt.entityType === "proposal")
    ) {
      const plans = receipt.entityType === "effect_plan"
        ? [{ plan_id: String(receipt.entityId) }]
        : await this
          .sql`SELECT plan_id FROM next_private.mutation_plan_seals WHERE workspace_id=${this.workspace} AND proposal_id=${
          String(receipt.entityId)
        }`;
      for (const plan of plans) {
        const targets = await this
          .sql`SELECT target_id FROM next_private.plan_targets WHERE workspace_id=${this.workspace} AND plan_id=${plan.plan_id}`;
        for (const target of targets) {
          await this.currentTaskScope(target.target_id);
        }
      }
    }
    if (receipt.payloadSha256 !== hash) mismatch(id);
    return receipt;
  }
  private async record(
    id: string,
    action: string,
    entityId: string,
    kind: string,
    before: number,
    after: number,
    hash: string,
    record: ObjectValue,
    scopes: Scope[],
    actor = this.access.actorId,
    changeKind: "upsert" | "tombstone" = "upsert",
  ): Promise<Receipt> {
    const now = await this.now();
    const changeId = crypto.randomUUID();
    const [sequence] = await this
      .sql`SELECT next_private.allocate_sequence(${this.workspace}) AS value`;
    await this.sql`INSERT INTO next_private.change_events
      (workspace_id,change_id,sequence,entity_id,revision,kind,record,committed_at,expires_at)
      VALUES (${this.workspace},${changeId},${sequence.value},${entityId},${after},${changeKind},
        ${
      this.sql.json(record)
    },${now},${now}::timestamptz+interval '2160 hours')`;
    const receiptId = crypto.randomUUID();
    await this.sql`INSERT INTO next_private.mutation_receipts
      (workspace_id,principal_id,mutation_id,receipt_id,actor_id,action,entity_id,entity_type,
       before_revision,after_revision,change_id,sequence,committed_at,payload_sha256)
      VALUES (${this.workspace},${actor},${id},${receiptId},${actor},${action},${entityId},${kind},
        ${before},${after},${changeId},${sequence.value},${now},${hash})`;
    for (const scope of distinct(scopes)) {
      await this.sql`INSERT INTO next_private.mutation_receipt_scopes
        (workspace_id,principal_id,mutation_id,project_id) VALUES (${this.workspace},${actor},${id},${scope})`;
    }
    return (await this.readReceipt(id, actor))!;
  }
  private async revision(
    id: string,
    expected: number,
    command: ObjectValue,
    scope?: Scope,
    deleteNow?: string,
  ) {
    const rows = await this
      .sql`UPDATE next_private.entities SET revision=revision+1,updated_at=${await this
      .now()},
      deleted_at=CASE WHEN ${deleteNow !== undefined} THEN ${deleteNow ?? null}::timestamptz ELSE deleted_at END,
      purge_after=CASE WHEN ${deleteNow !== undefined} THEN ${deleteNow ?? null}::timestamptz + interval '720 hours' ELSE purge_after END,
      scope_inbox=CASE WHEN ${scope === undefined} THEN scope_inbox ELSE ${
      scope === null
    } END
      WHERE workspace_id=${this.workspace} AND id=${id} AND revision=${expected}
        AND deleted_at IS NULL AND purged_at IS NULL RETURNING revision`;
    if (!rows.length) {
      conflict(command, Number((await this.entity(id))?.revision ?? expected));
    }
  }
  private async freshEntity(
    id: string,
    kind: string,
    mutationId: Json,
    scope?: Scope,
  ) {
    if (await this.entity(id)) {
      throw new DomainError(409, {
        code: "entity_id_conflict",
        mutationId,
        entityId: id,
        message: "Entity ID is already reserved",
        retryable: false,
      });
    }
    const now = await this.now();
    await this
      .sql`INSERT INTO next_private.entities(workspace_id,id,entity_type,created_at,updated_at,scope_inbox)
      VALUES (${this.workspace},${id},${kind},${now},${now},${
      (kind === "task" || kind === "work_session") && scope === null
    })`;
  }

  private async stage(
    effects: ObjectValue[],
    access = this.access,
    planId: string | null = null,
    approving = false,
    allowPlanning = false,
    extensions?: MutationExtensions,
  ): Promise<Staged> {
    const entries: Entry[] = [], scopes: Scope[] = [], reasons: string[] = [];
    const staged = new Map<string, ObjectValue>();
    const stagedKinds = new Map<string, string>();
    const load = async (id: string) => staged.get(id) ?? await this.task(id);
    const now = await this.now();
    for (const command of effects) {
      // The MCP adapter also accepts a status transition alongside a typed
      // patch. Validate both on prepare and approval before touching state.
      const planning = allowPlanning ? planningPatch(command) : null;
      if (planning) {
        if (access.actorKind !== "owner" || planId !== null) denied();
      } else if (command.action === "update_task" && Object.hasOwn(object(command.data), "status")) {
        const { status, ...patch } = object(command.data);
        if (status !== "open" && status !== "completed") invalid();
        validateMutation({ ...command, data: patch });
      } else validateMutation(command);
      if (command.workspaceId !== this.workspace) denied();
      if (
        !access.capabilities.includes("routine_write") &&
        !access.capabilities.includes("submit_proposals")
      ) denied();
      if (
        command.action === "set_field_protection" &&
        access.actorKind !== "owner"
      ) denied();
      const activeExtensions = effects.length === 1 ? extensions : undefined;
      const hash = await this.commandHash(command, activeExtensions);
      const bindings = await this
        .sql`SELECT * FROM next_private.plan_operation_bindings
        WHERE workspace_id=${this.workspace} AND principal_id=${access.actorId}
          AND (mutation_id=${String(command.mutationId)} OR child_mutation_id=${
        String(command.mutationId)
      })`;
      const binding = bindings[0];
      if (planId !== null) {
        if (
          !binding || binding.plan_id !== planId ||
          binding.mutation_id !== command.mutationId
        ) invalid("invalid_effect_plan");
        if (binding.payload_sha256 !== hash) mismatch(command.mutationId);
      } else if (binding) {
        if (
          binding.mutation_id === command.mutationId &&
          binding.payload_sha256 !== hash
        ) mismatch(command.mutationId);
        invalid("invalid_effect_plan");
      }
      let executionId = String(command.mutationId);
      const existing = await this.readReceipt(executionId, access.actorId);
      if (existing) {
        const seals = planId === null ? [] : await this
          .sql`SELECT proposal_id FROM next_private.mutation_plan_seals
          WHERE workspace_id=${this.workspace} AND plan_id=${planId}`;
        if (
          !approving || !binding || existing.action !== "submit_proposal" ||
          existing.entityId !== seals[0]?.proposal_id ||
          existing.payloadSha256 !== hash
        ) invalid("invalid_effect_plan");
        executionId = String(binding.child_mutation_id);
        if (await this.readReceipt(executionId, access.actorId)) {
          invalid("invalid_effect_plan");
        }
      }
      const id = String(command.entityId);
      const auxiliaryKind = ["create_project", "update_project", "delete_project", "restore_project"].includes(String(command.action)) ? "project"
        : ["create_session", "update_session", "delete_session", "restore_session"].includes(String(command.action)) ? "work_session" : null;
      const before = auxiliaryKind ? (staged.get(id) ?? await this.domain(id)) : await load(id);
      const metadata = await this.entity(id);
      let after: ObjectValue;
      let fields: string[];
      if (auxiliaryKind) {
        if (auxiliaryKind === "project" && (command.action === "create_project" || command.action === "update_project")) {
          if (access.actorKind === "connector") {
            if (access.connectionProvider !== "chatgpt" || !access.capabilities.includes("routine_write")) {
              denied();
            }
            if (command.action === "create_project" && !access.canCreateProjects) denied();
            if (
              command.action === "update_project" &&
              (!access.manageCreatedProjects || !(access.assistantProjectIds ?? []).includes(id))
            ) denied();
          }
        } else if (access.actorKind !== "owner") {
          denied();
        }
        const creating = String(command.action).startsWith("create_");
        const restoring = String(command.action).startsWith("restore_");
        const deleting = String(command.action).startsWith("delete_");
        if (creating && (metadata || staged.has(id))) {
          throw new DomainError(409, { code: "entity_id_conflict", mutationId: command.mutationId, entityId: id, message: "Identity already reserved", retryable: false });
        }
        if (!creating) {
          if (!metadata || metadata.entity_type !== auxiliaryKind || !before) missing();
          if (command.expectedRevision !== before.revision) conflict(command, Number(before.revision));
          if (restoring ? (!before.deletedAt || !before.purgeAfter || Date.parse(String(before.purgeAfter)) <= Date.parse(now)) : !!before.deletedAt) {
            throw new DomainError(409, { code: "entity_deleted", entityId: id, message: "Lifecycle precondition failed", retryable: false });
          }
        }
        const data = command.data ? object(command.data) : {};
        const next: ObjectValue = creating ? { id, workspaceId: this.workspace, revision: 1, createdAt: now,
          updatedAt: now, deletedAt: null, purgeAfter: null } : { ...before!, revision: Number(before!.revision) + 1, updatedAt: now };
        if (restoring) { next.deletedAt = null; next.purgeAfter = null; }
        if (deleting) { next.deletedAt = now; next.purgeAfter = new Date(Date.parse(now) + 720 * 3600 * 1000).toISOString(); }
        if (auxiliaryKind === "project") {
          if (!creating) {
            this.projectScope(id, access);
            scopes.push(id);
          } else {
            scopes.push(null);
          }
          if (creating) Object.assign(next, { title: "", notesMarkdown: "", palette: null });
          if (!deleting && !restoring && !planning) Object.assign(next, data);
          let resolvedPlanning = planning;
          if (!resolvedPlanning && activeExtensions?.projectDates && (command.action === "create_project" || command.action === "update_project")) {
            let currentStart: string | null = null;
            let currentTarget: string | null = null;
            if (!creating) {
              const [pp] = await this.sql`SELECT start_date::text AS start_date, target_date::text AS target_date
                FROM next_private.project_planning
                WHERE workspace_id=${this.workspace} AND entity_id=${id} AND entity_type='project'`;
              currentStart = pp?.start_date ? String(pp.start_date) : null;
              currentTarget = pp?.target_date ? String(pp.target_date) : null;
            }
            const nextStart = activeExtensions.projectDates.startDate !== undefined
              ? activeExtensions.projectDates.startDate
              : currentStart;
            const nextTarget = activeExtensions.projectDates.targetDate !== undefined
              ? activeExtensions.projectDates.targetDate
              : currentTarget;
            const dates = validateProjectDates(nextStart, nextTarget);
            resolvedPlanning = { version: 1, startDate: dates.startDate, targetDate: dates.targetDate };
          }
          if (deleting) {
            const [members] = await this.sql`SELECT count(*)::int AS count FROM next_private.tasks t JOIN next_private.entities e USING(workspace_id,id)
              WHERE t.workspace_id=${this.workspace} AND t.project_id=${id} AND e.deleted_at IS NULL`;
            if (members.count > 0) invalid("review_required");
            const impact = await payloadHash({ projectId: id, projectRevision: before!.revision, taskIds: [], taskRevisions: {}, sessionIds: [] });
            if (data.impactHash !== impact) conflict(command, Number(before!.revision));
          }
          entries.push({ command, before, after: next, fields: planning ? [] : Object.keys(data), executionId,
            entityType: auxiliaryKind, payloadSha256: hash, ...(resolvedPlanning ? { planning: resolvedPlanning } : {}) });
          staged.set(id, next); stagedKinds.set(id, auxiliaryKind); continue;
        }
        const taskId = creating ? String(data.taskId) : String(before!.taskId);
        const parent = await load(taskId);
        const parentKind = stagedKinds.get(taskId) ?? (await this.entity(taskId))?.entity_type;
        if (!parent || parentKind !== "task" || parent.deletedAt) invalid("invalid_session_parent");
        this.projectScope(parent.projectId as Scope, access); scopes.push(parent.projectId as Scope);
        if (creating) next.taskId = taskId;
        if (!deleting && !restoring) {
          const timing = object(data.timing);
          if (timing.kind !== "resolved" || Date.parse(String(timing.endAt)) <= Date.parse(String(timing.startAt))) invalid();
          try { new Intl.DateTimeFormat("en", { timeZone: String(timing.timeZoneId) }); } catch { invalid(); }
          next.timing = { ...timing, startAt: new Date(String(timing.startAt)).toISOString(), endAt: new Date(String(timing.endAt)).toISOString() };
        }
        const states = (parent.fieldStates as ObjectValue[]).map((v) => ({ ...v }));
        const old = states.find((v) => v.field === "sessionTiming");
        const state: ObjectValue = { field: "sessionTiming", lastWriterKind: "owner",
          lastMutationId: command.mutationId, protected: old?.protected ?? false, protectedAt: old?.protectedAt ?? null };
        if (access.actorKind === "owner" && old?.lastWriterKind === "assistant") { state.protected = true; state.protectedAt = now; }
        const parentAfter: ObjectValue = { ...parent, revision: Number(parent.revision) + 1, updatedAt: now,
          fieldStates: [...states.filter((v) => v.field !== "sessionTiming"), state].sort((a,b) => String(a.field).localeCompare(String(b.field))) };
        const parentMutation = "effect:" + await payloadHash({ mutation: command.mutationId, task: taskId });
        entries.push({ command, before, after: next, fields: ["sessionTiming"], executionId, entityType: auxiliaryKind });
        entries.push({ command: { ...command, mutationId: parentMutation, entityId: taskId, action: "update_task", expectedRevision: parent.revision, data: {} },
          before: parent, after: parentAfter, fields: ["sessionTiming"], executionId: parentMutation, operationMutationId: executionId });
        staged.set(id, next); stagedKinds.set(id, auxiliaryKind); staged.set(taskId, parentAfter); stagedKinds.set(taskId, "task");
        continue;
      }
      if (command.action === "add_source_reference") {
        const data = object(command.data);
        const targetId = String(data.entityId);
        const targetType = String(data.entityType);
        if (targetType !== "task") invalid("invalid_target_type");

        const target = await load(targetId);
        if (!target || target.deletedAt) {
          throw new DomainError(409, {
            code: "entity_deleted",
            mutationId: command.mutationId,
            entityId: targetId,
            message: "Target task does not exist or is deleted",
            retryable: false,
          });
        }

        this.projectScope(target.projectId as Scope, access);
        scopes.push(target.projectId as Scope);

        if (metadata || staged.has(id)) {
          throw new DomainError(409, {
            code: "entity_id_conflict",
            mutationId: command.mutationId,
            entityId: id,
            message: "Entity ID is already reserved",
            retryable: false,
          });
        }

        const duplicates = await this.sql`
          SELECT id FROM next_private.source_refs
          WHERE workspace_id = ${this.workspace}
            AND provider = ${String(data.provider)}
            AND (source_account_id IS NOT DISTINCT FROM ${data.sourceAccountId !== null ? String(data.sourceAccountId) : null})
            AND source_container_id = ${String(data.sourceContainerId)}
            AND source_item_id = ${String(data.sourceItemId)}
        `;
        if (duplicates.length > 0) {
          throw new DomainError(409, {
            code: "duplicate_source_reference",
            mutationId: command.mutationId,
            entityId: id,
            message: "Source reference already exists for this provider and item",
            retryable: false,
          });
        }

        after = {
          id,
          workspaceId: this.workspace,
          revision: 1,
          createdAt: now,
          updatedAt: now,
          deletedAt: null,
          purgeAfter: null,
          targetEntityType: "task",
          targetEntityId: targetId,
          provider: String(data.provider),
          sourceAccountId: data.sourceAccountId !== null ? String(data.sourceAccountId) : null,
          sourceContainerId: String(data.sourceContainerId),
          sourceItemId: String(data.sourceItemId),
          url: data.url !== null ? String(data.url) : null,
          observedAt: String(data.observedAt),
          projectId: target.projectId,
        };
        fields = [];
        staged.set(id, after);
        entries.push({ command, before: null, after, fields, executionId });
        continue;
      }
      if (command.action === "create_task") {
        if (metadata || staged.has(id)) {
          throw new DomainError(409, {
            code: "entity_id_conflict",
            mutationId: command.mutationId,
            entityId: id,
            message: "Entity ID is already reserved",
            retryable: false,
          });
        }
        const data = object(command.data);
        after = {
          id,
          workspaceId: this.workspace,
          revision: 1,
          createdAt: now,
          updatedAt: now,
          deletedAt: null,
          purgeAfter: null,
          parentId: null,
          projectId: null,
          sortKey: id,
          title: "",
          descriptionMarkdown: "",
          status: "open",
          completedAt: null,
          due: null,
          priority: null,
          estimateSeconds: null,
          spentSeconds: null,
          tags: [],
          links: [],
          recurrence: null,
          fieldStates: [],
          ...data,
        };
        fields = [...FIELDS];
      } else {
        if (metadata?.deleted_at || metadata?.purged_at || before?.deletedAt) {
          this.projectScope(
            before
              ? before.projectId as Scope
              : metadata?.scope_inbox
              ? null
              : "",
            access,
          );
          throw new DomainError(409, {
            code: "entity_deleted",
            mutationId: command.mutationId,
            entityId: id,
            deletedRevision: Number(metadata?.revision ?? before?.revision),
            message: "Deleted task cannot be edited",
            retryable: false,
          });
        }
        if (!before) missing();
        this.projectScope(before.projectId as Scope, access);
        if (command.expectedRevision !== before.revision) {
          conflict(command, Number(before.revision));
        }
        if (Number(before.revision) >= Number.MAX_SAFE_INTEGER) invalid();
        after = structuredClone(before);
        after.revision = Number(before.revision) + 1;
        after.updatedAt = now;
        scopes.push(before.projectId as Scope);
        if (command.action === "update_task") {
          const data = object(command.data);
          fields = planning ? [] : Object.keys(data);
          if (!planning) Object.assign(after, data);
          if (data.status !== undefined) {
            if (before.recurrence !== null && data.status !== before.status) invalid("invalid_recurrence");
            after.completedAt = data.status === "completed" ? before.completedAt ?? now : null;
          }
        } else if (command.action === "set_field_protection") {
          fields = object(command.data).fields as string[];
        } else if (command.action === "delete_task") {
          const dependents = await this.sql`SELECT e.id FROM next_private.entities e
            LEFT JOIN next_private.tasks child ON child.workspace_id=e.workspace_id AND child.id=e.id
            LEFT JOIN next_private.work_sessions session ON session.workspace_id=e.workspace_id AND session.id=e.id
            WHERE e.workspace_id=${this.workspace} AND e.deleted_at IS NULL AND e.purged_at IS NULL
              AND (child.parent_id=${id} OR session.task_id=${id})`;
          if (dependents.some((row) => !staged.get(String(row.id))?.deletedAt)) invalid("review_required");
          fields = [];
          after.deletedAt = now;
          const purgeDate = new Date(new Date(now).getTime() + 720 * 3600 * 1000).toISOString();
          after.purgeAfter = purgeDate;
          if (access.actorKind === "connector") {
            reasons.push("deletion_requires_review");
          }
        } else {
          fields = ["status"];
          if (command.action === "complete_task") {
            if (before.status !== "completed" && before.recurrence !== null) {
              invalid("invalid_recurrence");
            }
            after.status = "completed";
            after.completedAt = before.status === "completed"
              ? before.completedAt
              : now;
          } else {
            after.status = "open";
            after.completedAt = null;
          }
        }
      }
      this.projectScope(after.projectId as Scope, access);
      scopes.push(after.projectId as Scope);
      if (after.projectId !== null) {
        const stagedProject = staged.get(String(after.projectId));
        const project = await this.entity(String(after.projectId));
        if (!(stagedProject && stagedKinds.get(String(after.projectId)) === "project" && !stagedProject.deletedAt) &&
          (!project || project.entity_type !== "project" || project.deleted_at || project.purged_at)) invalid("invalid_project_reference");
      }
      // Walk the staged graph, including earlier creates and reparents in this group.
      const seen = new Set([id]);
      let parent = after.parentId;
      while (parent !== null) {
        if (seen.has(String(parent))) invalid();
        seen.add(String(parent));
        const task = await load(String(parent));
        if (!task || task.deletedAt) invalid();
        this.projectScope(task.projectId as Scope, access);
        scopes.push(task.projectId as Scope);
        parent = task.parentId;
      }
      const states = new Map(
        (after.fieldStates as ObjectValue[]).map((f) => [String(f.field), f]),
      );
      for (const field of fields) {
        const old = states.get(field);
        if (access.actorKind === "connector" && old?.protected) {
          reasons.push("protected_field");
        }
        const state: ObjectValue = old ? structuredClone(old) : {
          field,
          lastWriterKind: access.actorKind === "connector"
            ? "assistant"
            : "owner",
          lastMutationId: command.mutationId,
          protected: false,
          protectedAt: null,
        };
        if (command.action === "set_field_protection") {
          state.protected = object(command.data).enabled;
          state.protectedAt = state.protected ? now : null;
        } else {
          if (
            access.actorKind === "owner" && old?.lastWriterKind === "assistant"
          ) {
            state.protected = true;
            state.protectedAt = now;
          }
          state.lastWriterKind = access.actorKind === "connector"
            ? "assistant"
            : "owner";
          state.lastMutationId = command.mutationId;
        }
        states.set(field, state);
      }
      after.fieldStates = [...states.values()].sort((a, b) =>
        String(a.field).localeCompare(String(b.field))
      );
      if (
        access.actorKind === "connector" && before &&
        after.projectId !== before.projectId
      ) reasons.push("project_change");
      let taskRemainingSeconds: number | null | undefined;
      if (!planning && activeExtensions?.remainingSeconds !== undefined && (command.action === "create_task" || command.action === "update_task")) {
        const rem = activeExtensions.remainingSeconds;
        if (rem !== null && (typeof rem !== "number" || !Number.isSafeInteger(rem) || rem < 0)) {
          invalid("invalid_ticket_planning");
        }
        if (after.status === "completed") invalid("invalid_planning_transition");
        taskRemainingSeconds = rem;
      }
      staged.set(id, after); stagedKinds.set(id, "task");
      entries.push({ command, before, after, fields, executionId, payloadSha256: hash, ...(planning ? { planning } : {}),
        ...(taskRemainingSeconds !== undefined ? { taskRemainingSeconds } : {}) });
    }
    const taskCount = new Set(entries.filter((e) => !e.operationMutationId && e.command.action !== "add_source_reference")
      .map(e => e.entityType === "work_session" ? e.after.taskId : e.command.entityId)).size;
    if (taskCount > 1) reasons.push("multi_task");
    if (
      access.actorKind === "connector" &&
      !access.capabilities.includes("routine_write")
    ) reasons.push("proposal_only_grant");
    return { entries, scopes: distinct(scopes), reasons: distinct(reasons) };
  }

  private async persist(
    staged: Staged,
    access = this.access,
  ): Promise<Receipt[]> {
    const receipts: Receipt[] = [];
    for (const entry of staged.entries) {
      const { command, before, after: a, fields } = entry;
      const id = String(a.id);
      if (entry.entityType === "project" || entry.entityType === "work_session") {
        const kind = entry.entityType;
        const scope = kind === "project" ? id : ((await this.task(String(a.taskId)))?.projectId ?? null) as Scope;
        if (!before) await this.freshEntity(id, kind, command.mutationId, scope);
        else if (String(command.action).startsWith("restore_")) {
          const rows = await this.sql`UPDATE next_private.entities SET revision=revision+1,updated_at=${await this.now()},deleted_at=NULL,purge_after=NULL
            WHERE workspace_id=${this.workspace} AND id=${id} AND revision=${Number(before.revision)}
              AND deleted_at IS NOT NULL AND purged_at IS NULL AND clock_timestamp()<purge_after RETURNING id`;
          if (!rows.length) conflict(command, Number(before.revision));
        } else await this.revision(id, Number(before.revision), command, scope, a.deletedAt ? String(a.deletedAt) : undefined);
        if (kind === "project") {
          if (!before) {
            await this.sql`INSERT INTO next_private.projects(workspace_id,id,title,notes_markdown,palette)
              VALUES (${this.workspace},${id},${String(a.title)},${String(a.notesMarkdown)},${a.palette as Scope})`;
            if (access.actorKind === "connector" && access.connectionId) {
              await this.sql`INSERT INTO next_private.assistant_projects(workspace_id,project_id,connection_id)
                VALUES (${this.workspace},${id},${access.connectionId}) ON CONFLICT DO NOTHING`;
            }
          } else {
            await this.sql`UPDATE next_private.projects SET title=${String(a.title)},notes_markdown=${String(a.notesMarkdown)},palette=${a.palette as Scope}
              WHERE workspace_id=${this.workspace} AND id=${id}`;
          }
        } else {
          const timing = object(a.timing);
          if (!before) await this.sql`INSERT INTO next_private.work_sessions(workspace_id,id,task_id,timing_kind,start_at,end_at,time_zone_id)
            VALUES (${this.workspace},${id},${String(a.taskId)},'resolved',${String(timing.startAt)},${String(timing.endAt)},${String(timing.timeZoneId)})`;
          else if (command.action === "update_session") await this.sql`UPDATE next_private.work_sessions SET timing_kind='resolved',
            start_at=${String(timing.startAt)},end_at=${String(timing.endAt)},time_zone_id=${String(timing.timeZoneId)},
            local_date=NULL,start_minute=NULL,end_minute=NULL WHERE workspace_id=${this.workspace} AND id=${id}`;
        }
        if (entry.planning) {
          const dates = entry.planning;
          const rows = await this.sql`UPDATE next_private.project_planning SET
            start_date=${dates.startDate as Scope},target_date=${dates.targetDate as Scope}
            WHERE workspace_id=${this.workspace} AND entity_id=${id} AND entity_type='project' RETURNING entity_id`;
          if (!rows.length) missing();
        }
        await this.sql`DELETE FROM next_private.entity_project_scopes WHERE workspace_id=${this.workspace} AND entity_id=${id}`;
        if (scope !== null) await this.sql`INSERT INTO next_private.entity_project_scopes(workspace_id,entity_id,project_id) VALUES (${this.workspace},${id},${scope})`;
        const receiptScopes = kind === "project" && !before ? [id] : staged.scopes;
        receipts.push(await this.record(entry.executionId, String(command.action), id, kind, Number(before?.revision ?? 0), Number(a.revision),
          entry.payloadSha256 ?? await payloadHash(command), a, receiptScopes, access.actorId, a.deletedAt ? "tombstone" : "upsert"));
        continue;
      }
      if (command.action === "add_source_reference") {
        await this.freshEntity(
          id,
          "source_reference",
          command.mutationId,
          a.projectId as Scope,
        );
        await this.sql`
          INSERT INTO next_private.source_refs(
            workspace_id, id, target_entity_id, target_entity_type,
            provider, source_account_id, source_container_id, source_item_id,
            url, observed_at
          ) VALUES (
            ${this.workspace}, ${id}, ${String(a.targetEntityId)}, 'task',
            ${String(a.provider)}, ${a.sourceAccountId as Scope}, ${String(a.sourceContainerId)}, ${String(a.sourceItemId)},
            ${a.url as Scope}, ${String(a.observedAt)}::timestamptz
          )
        `;
        await this.sql`DELETE FROM next_private.entity_project_scopes WHERE workspace_id=${this.workspace} AND entity_id=${id}`;
        if (a.projectId !== null) {
          await this.sql`INSERT INTO next_private.entity_project_scopes(workspace_id,entity_id,project_id)
            VALUES (${this.workspace},${id},${String(a.projectId)})`;
        }
        const hash = await payloadHash(command);
        const receipt = await this.record(
          entry.executionId,
          String(command.action),
          id,
          "source_reference",
          0,
          1,
          hash,
          a,
          staged.scopes,
          access.actorId,
        );
        receipts.push(receipt);
        continue;
      }
      if (!before) {
        await this.freshEntity(
          id,
          "task",
          command.mutationId,
          a.projectId as Scope,
        );
      } else {
        await this.revision(
          id,
          Number(before.revision),
          command,
          a.projectId as Scope,
          command.action === "delete_task" ? String(a.deletedAt) : undefined,
        );
      }
      const due = a.due === null ? null : object(a.due);
      if (!before) {
        await this
          .sql`INSERT INTO next_private.tasks(workspace_id,id,sort_key,title)
          VALUES (${this.workspace},${id},${String(a.sortKey)},${
          String(a.title)
        })`;
      }
      await this.sql`UPDATE next_private.tasks SET project_id=${a
        .projectId as Scope},parent_id=${a.parentId as Scope},
        sort_key=${String(a.sortKey)},title=${
        String(a.title)
      },description_markdown=${String(a.descriptionMarkdown)},
        status=${String(a.status)},completed_at=${a
        .completedAt as Scope},due_kind=${due ? String(due.kind) : null},
        due_date=${due?.kind === "date" ? String(due.date) : null},due_at=${
        due?.kind === "instant" ? String(due.at) : null
      },
        priority=${a.priority as Scope},estimate_seconds=${a.estimateSeconds as
        | number
        | null},spent_seconds=${a.spentSeconds as number | null},
        tags=${this.sql.array(a.tags as string[])}::text[],links=${
        this.sql.array(a.links as string[])
      }::text[]
        WHERE workspace_id=${this.workspace} AND id=${id}`;
      if (entry.planning) {
        const patch = entry.planning;
        const state = String(patch.state), basis = String(patch.creditBasis);
        const remaining = patch.remainingSeconds as number | null, credit = patch.creditSeconds as number | null;
        const rows = await this.sql`UPDATE next_private.project_planning SET
          work_state=${state}, remaining_seconds=${remaining}, credit_seconds=${credit}, credit_basis=${basis}
          WHERE workspace_id=${this.workspace} AND entity_id=${id} AND entity_type='task'
            AND CASE WHEN work_state='completed' THEN
              ${state}='completed' AND ${basis}='manual' AND remaining_seconds IS NOT DISTINCT FROM ${remaining}::bigint
            ELSE ${state}<>'completed' AND credit_basis=${basis} AND credit_seconds IS NOT DISTINCT FROM ${credit}::bigint
            END RETURNING entity_id`;
        if (!rows.length) invalid("invalid_planning_transition");
      } else if (entry.taskRemainingSeconds !== undefined) {
        const rows = await this.sql`UPDATE next_private.project_planning SET
          remaining_seconds=${entry.taskRemainingSeconds}
          WHERE workspace_id=${this.workspace} AND entity_id=${id} AND entity_type='task'
            AND work_state<>'completed' RETURNING entity_id`;
        if (!rows.length) invalid("invalid_planning_transition");
      }
      // Scope markers survive task content removal and support authorized minimal replay.
      await this
        .sql`DELETE FROM next_private.entity_project_scopes WHERE workspace_id=${this.workspace} AND entity_id=${id}`;
      if (a.projectId !== null) {
        await this
          .sql`INSERT INTO next_private.entity_project_scopes(workspace_id,entity_id,project_id)
        VALUES (${this.workspace},${id},${String(a.projectId)})`;
      }
      for (const state of a.fieldStates as ObjectValue[]) {
        await this
          .sql`INSERT INTO next_private.field_states(workspace_id,task_id,field,last_writer_kind,last_mutation_id,protected,protected_at)
          VALUES (${this.workspace},${id},${String(state.field)},${
          String(state.lastWriterKind)
        },${state.lastMutationId as Scope},
            ${Boolean(state.protected)},${state.protectedAt as Scope})
          ON CONFLICT(workspace_id,task_id,field) DO UPDATE SET last_writer_kind=EXCLUDED.last_writer_kind,
            last_mutation_id=EXCLUDED.last_mutation_id,protected=EXCLUDED.protected,protected_at=EXCLUDED.protected_at`;
      }
      const hash = entry.payloadSha256 ?? await payloadHash(command);
      const receipt = await this.record(
        entry.executionId,
        String(command.action),
        id,
        "task",
        Number(before?.revision ?? 0),
        Number(a.revision),
        hash,
        a,
        staged.scopes,
        access.actorId,
        command.action === "delete_task" ? "tombstone" : "upsert",
      );
      const now = await this.now();
      await this
        .sql`INSERT INTO next_private.task_history(workspace_id,id,task_id,actor_id,actor_kind,
        before_revision,after_revision,changed_fields,record,changed_at,expires_at)
        VALUES (${this.workspace},${crypto.randomUUID()},${id},${access.actorId},${
        access.actorKind === "connector" ? "assistant" : "owner"
      },
          ${Number(before?.revision ?? 0)},${Number(a.revision)},${
        this.sql.array(command.action === "delete_task" ? ["deletedAt", "purgeAfter"] : fields)
      }::text[],${this.sql.json(a)},
          ${now},${now}::timestamptz+interval '2160 hours')`;
      receipts.push(receipt);
    }
    for (const entry of staged.entries) if (entry.operationMutationId) {
      await this.sql`INSERT INTO next_private.mutation_related_receipts(workspace_id,principal_id,mutation_id,related_mutation_id)
        VALUES (${this.workspace},${access.actorId},${entry.operationMutationId},${entry.executionId})`;
    }
    return receipts;
  }

  async canonicalDomainResult(result: { status: number; body: ObjectValue }, planning = false) {
    if (result.status !== 200 || !result.body.changeId) return result;
    const rows = await this.sql`SELECT c.change_id,c.sequence,c.entity_id,c.revision,c.kind,c.record,c.planning,r.entity_type
      FROM next_private.mutation_receipts r JOIN next_private.change_events c ON c.workspace_id=r.workspace_id AND c.change_id=r.change_id
      WHERE r.workspace_id=${this.workspace} AND r.principal_id=${this.access.actorId}
        AND (r.mutation_id=${String(result.body.mutationId)} OR r.mutation_id IN
          (SELECT related_mutation_id FROM next_private.mutation_related_receipts WHERE workspace_id=${this.workspace}
            AND principal_id=${this.access.actorId} AND mutation_id=${String(result.body.mutationId)})) ORDER BY c.sequence`;
    const [expected] = await this.sql`SELECT 1 + count(*)::int AS count FROM next_private.mutation_related_receipts
      WHERE workspace_id=${this.workspace} AND principal_id=${this.access.actorId} AND mutation_id=${String(result.body.mutationId)}`;
    if (rows.length !== Number(expected.count)) throw new DomainError(410, { code: "change_expired", snapshotRequired: true, message: "Canonical content expired; reconcile snapshot", retryable: false });
    return { status: 200, body: { ...result.body, canonicalChanges: rows.map((r) => ({ changeId: r.change_id, workspaceId: this.workspace,
      sequence: Number(r.sequence), entityId: r.entity_id, entityType: r.entity_type, revision: Number(r.revision), kind: r.kind, record: planning && r.planning ? { ...r.record, planning: r.planning } : r.record as ObjectValue })) } };
  }

  async canonicalTaskResult(result: { status: number; body: ObjectValue }) {
    if (result.status !== 200 || result.body.entityType !== "task") return result;
    const [event] = await this.sql`SELECT kind, record FROM next_private.change_events
      WHERE workspace_id=${this.workspace} AND change_id=${String(result.body.changeId)}`;
    if (!event) throw new DomainError(410, {
      code: "change_expired", message: "Committed task change is no longer retained", retryable: false,
    });
    return { status: 200, body: { ...result.body, kind: String(event.kind), confirmedRecord: event.record as ObjectValue } };
  }

  async mutate(
    command: ObjectValue,
    planId: string | null,
    allowPlanning = false,
    extensions?: MutationExtensions,
  ): Promise<{ status: number; body: ObjectValue }> {
    if (command.workspaceId !== this.workspace) denied();
    const hash = await this.commandHash(command, extensions);
    const effectHash = await payloadHash(command);
    const replay = await this.replay(String(command.mutationId), hash);
    if (replay) {
      if (replay.action === "submit_proposal") {
        return {
          status: 202,
          body: await this.policy(String(replay.entityId), replay),
        };
      }
      return { status: 200, body: replay };
    }
    if (this.access.actorKind === "connector") {
      if (!planId) invalid("invalid_effect_plan");
      const plan = await this.loadPlan(planId);
      await this.origin(plan, String(command.mutationId));
      if (
        plan.principal_id !== this.access.actorId ||
        !Array.isArray(plan.effects) || plan.effects.length !== 1 ||
        await payloadHash(plan.effects[0] as Json) !== effectHash ||
        !["prepared", "awaiting_review"].includes(String(plan.status))
      ) invalid("invalid_effect_plan");
      const staged = await this.stage([command], this.access, planId, false, false, extensions);
      if (plan.status === "awaiting_review") {
        return await this.awaitReview(
          planId,
          String(command.mutationId),
          hash,
          staged.scopes,
        );
      }
      if (staged.reasons.length) invalid("invalid_effect_plan");
      const receipts = await this.persist(staged);
      await this.setPlanStatus(planId, "applied");
      await this.link(planId, receipts);
      // The plan transition has its own feed event; its seal-preparation receipt remains immutable.
      await this.eventOnly(
        planId,
        "effect_plan",
        await this.planRecord(planId),
      );
      return { status: 200, body: receipts[0] };
    }
    const staged = await this.stage([command], this.access, null, false, allowPlanning, extensions);
    return { status: 200, body: (await this.persist(staged))[0] };
  }

  private async eventOnly(id: string, _kind: string, record: ObjectValue) {
    const [seq] = await this
      .sql`SELECT next_private.allocate_sequence(${this.workspace}) AS value`;
    const now = await this.now();
    await this
      .sql`INSERT INTO next_private.change_events(workspace_id,change_id,sequence,entity_id,revision,kind,record,committed_at,expires_at)
      VALUES (${this.workspace},${crypto.randomUUID()},${seq.value},${id},${
      Number(record.revision)
    },'upsert',${this.sql.json(record)},
        ${now},${now}::timestamptz+interval '2160 hours')`;
  }
  private async loadPlan(id: string): Promise<Row> {
    const rows = await this
      .sql`SELECT p.*,e.revision,e.created_at,e.updated_at,e.deleted_at
      FROM next_private.effect_plans p JOIN next_private.entities e USING(workspace_id,id)
      WHERE p.workspace_id=${this.workspace} AND p.id=${id} AND e.deleted_at IS NULL AND e.purged_at IS NULL`;
    if (!rows.length) missing();
    return rows[0];
  }
  private async planRecord(id: string, replay = false): Promise<ObjectValue> {
    let p: Row;
    if (!replay) p = await this.loadPlan(id);
    else {
      const metadata = await this
        .sql`SELECT s.*,e.revision,e.created_at,e.updated_at,e.deleted_at,e.purged_at
        FROM next_private.mutation_plan_seals s JOIN next_private.entities e ON e.workspace_id=s.workspace_id AND e.id=s.plan_id
        WHERE s.workspace_id=${this.workspace} AND s.plan_id=${id}`;
      if (!metadata.length) missing();
      if (metadata[0].purged_at !== null) {
        p = { ...metadata[0], effects: [], status: "purged" };
      } else {
        const live = await this
          .sql`SELECT p.*,e.revision,e.created_at,e.updated_at,e.deleted_at
          FROM next_private.effect_plans p JOIN next_private.entities e USING(workspace_id,id)
          WHERE p.workspace_id=${this.workspace} AND p.id=${id}`;
        if (!live.length) missing();
        p = live[0];
      }
    }
    const targets = await this
      .sql`SELECT target_id FROM next_private.plan_targets WHERE workspace_id=${this.workspace} AND plan_id=${id} ORDER BY target_id`;
    const proposals = await this
      .sql`SELECT proposal_id AS id FROM next_private.mutation_plan_seals WHERE workspace_id=${this.workspace} AND plan_id=${id}`;
    return {
      id,
      workspaceId: this.workspace,
      revision: Number(p.revision),
      createdAt: iso(p.created_at),
      updatedAt: iso(p.updated_at),
      deletedAt: iso(p.deleted_at),
      effects: p.effects as Json,
      payloadSha256: String(p.payload_sha256),
      origin: String(p.origin),
      connectionId: nullable(p.connection_id),
      runId: nullable(p.run_id),
      requiresReview: Boolean(p.requires_review),
      reviewReasons: p.review_reasons as Json,
      proposalId: proposals[0]?.id ?? null,
      status: String(p.status),
      targetEntityIds: targets.map((r) => r.target_id),
    };
  }
  private async proposalRecord(
    id: string,
    replay = false,
  ): Promise<ObjectValue> {
    const rows = await this
      .sql`SELECT p.*,e.revision,e.created_at,e.updated_at,e.deleted_at
      FROM next_private.proposals p JOIN next_private.entities e USING(workspace_id,id)
      WHERE p.workspace_id=${this.workspace} AND p.id=${id} AND e.purged_at IS NULL AND (${replay} OR e.deleted_at IS NULL)`;
    let p: Row | undefined = rows[0];
    if (!p && replay) {
      const metadata = await this
        .sql`SELECT s.*,e.revision,e.created_at,e.updated_at,e.deleted_at
        FROM next_private.mutation_plan_seals s JOIN next_private.entities e ON e.workspace_id=s.workspace_id AND e.id=s.proposal_id
        WHERE s.workspace_id=${this.workspace} AND s.proposal_id=${id} AND e.purged_at IS NOT NULL`;
      if (metadata.length) {
        p = {
          ...metadata[0],
          status: "purged",
          decision_at: null,
          approved_by_user_id: null,
        };
      }
    }
    if (!p) missing();
    const targets = await this
      .sql`SELECT target_id FROM next_private.plan_targets WHERE workspace_id=${this.workspace} AND plan_id=${
      String(p.plan_id)
    } ORDER BY target_id`;
    const sources = await this
      .sql`SELECT source_id FROM next_private.proposal_sources WHERE workspace_id=${this.workspace} AND proposal_id=${id} ORDER BY source_id`;
    return {
      id,
      workspaceId: this.workspace,
      revision: Number(p.revision),
      createdAt: iso(p.created_at),
      updatedAt: iso(p.updated_at),
      deletedAt: iso(p.deleted_at),
      planId: String(p.plan_id),
      payloadSha256: String(p.payload_sha256),
      targetEntityIds: targets.map((t) => t.target_id),
      sourceReferenceIds: sources.map((s) => s.source_id),
      status: String(p.status),
      reviewReasons: p.review_reasons as Json,
      decisionAt: iso(p.decision_at),
      approvedByUserId: nullable(p.approved_by_user_id),
    };
  }
  private async policy(id: string, receipt: Receipt): Promise<ObjectValue> {
    const record = await this.proposalRecord(id, true);
    return {
      code: "proposal_required",
      message: "Exact owner confirmation required",
      reasons: record.reviewReasons,
      proposalId: id,
      retryable: false,
      creationReceipt: receipt,
    };
  }
  private async awaitReview(
    planId: string,
    mutationId: string,
    hash: string,
    scopes: Scope[],
  ) {
    const proposals = await this
      .sql`SELECT id FROM next_private.proposals WHERE workspace_id=${this.workspace}
      AND plan_id=${planId} AND status='pending'`;
    if (proposals.length !== 1) invalid("invalid_effect_plan");
    const id = String(proposals[0].id), before = await this.proposalRecord(id);
    await this.revision(id, Number(before.revision), {
      mutationId,
      entityId: id,
      expectedRevision: before.revision,
    });
    const record = await this.proposalRecord(id);
    const receipt = await this.record(
      mutationId,
      "submit_proposal",
      id,
      "proposal",
      Number(before.revision),
      Number(record.revision),
      hash,
      record,
      scopes,
    );
    return { status: 202, body: await this.policy(id, receipt) };
  }
  private async origin(
    plan: Row,
    mutationId: string,
  ): Promise<AuthorizedAccess> {
    if (
      !plan.principal_id || plan.status === "invalidated" ||
      plan.status === "purged"
    ) invalid("invalid_effect_plan");
    if (plan.origin === "owner") {
      if (
        plan.principal_id !== `owner:${this.access.subjectUserId}` ||
        plan.connection_id !== null
      ) denied();
      return {
        ...this.access,
        actorId: String(plan.principal_id),
        actorKind: "owner",
        connectionId: null,
        grantVersion: null,
        capabilities: ["read", "routine_write", "submit_proposals"],
        projectScope: { allOwned: true, projectIds: [], includeInbox: true },
      };
    }
    const rows = await this
      .sql`SELECT * FROM next_private.connections WHERE workspace_id=${this.workspace}
      AND id=${
      String(plan.connection_id)
    } AND status='active' AND revoked_at IS NULL FOR UPDATE`;
    if (
      !rows.length || plan.principal_id !== `connector:${plan.connection_id}`
    ) denied();
    const c = rows[0];
    if (Number(c.grant_version) !== Number(plan.prepared_grant_version)) {
      conflict({
        mutationId,
        entityId: String(c.id),
        expectedRevision: Number(plan.prepared_grant_version),
      }, Number(c.grant_version));
    }
    const scope = await loadEffectiveConnectionScope(
      this.sql,
      this.workspace,
      String(c.id),
      Number(c.grant_version),
    );
    if (!c.capabilities.includes("read")) denied();
    return {
      ...this.access,
      actorId: String(plan.principal_id),
      actorKind: "connector",
      connectionId: String(c.id),
      connectionProvider: String(c.provider),
      grantVersion: Number(c.grant_version),
      capabilities: c.capabilities,
      canCreateProjects: scope.canCreateProjects,
      manageCreatedProjects: scope.manageCreatedProjects,
      assistantProjectIds: scope.assistantProjectIds,
      projectScope: {
        allOwned: false,
        projectIds: scope.projectIds,
        includeInbox: c.include_inbox,
      },
    };
  }
  private async seal(
    id: string,
    effects: ObjectValue[],
    staged: Staged,
    mutationId: Json,
    runId: string | null = null,
    extensions?: MutationExtensions,
  ): Promise<string | null> {
    await this.freshEntity(id, "effect_plan", mutationId);
    const hash = await payloadHash(effects);
    const requires = staged.reasons.length > 0;
    await this
      .sql`INSERT INTO next_private.effect_plans(workspace_id,id,payload_sha256,origin,connection_id,run_id,
      requires_review,review_reasons,status,effects,principal_id,prepared_grant_version)
      VALUES (${this.workspace},${id},${hash},${
      this.access.actorKind === "owner" ? "owner" : "connector"
    },${this.access.connectionId},${runId},
        ${requires},${this.sql.array(staged.reasons)}::text[],${
      requires ? "awaiting_review" : "prepared"
    },${this.sql.json(effects)},
        ${this.access.actorId},${this.access.grantVersion})`;
    for (
      const target of distinct(effects.map((e) => String(e.entityId))).sort()
    ) {
      await this
        .sql`INSERT INTO next_private.plan_targets(workspace_id,plan_id,target_id) VALUES (${this.workspace},${id},${target})`;
    }
    const proposalId = requires ? crypto.randomUUID() : null;
    if (proposalId !== null) {
      await this.freshEntity(proposalId, "proposal", mutationId);
      await this
        .sql`INSERT INTO next_private.proposals(workspace_id,id,plan_id,payload_sha256,status,review_reasons)
        VALUES (${this.workspace},${proposalId},${id},${hash},'pending',${
        this.sql.array(staged.reasons)
      }::text[])`;
    }
    await this
      .sql`INSERT INTO next_private.mutation_plan_seals(workspace_id,plan_id,principal_id,payload_sha256,
      origin,connection_id,run_id,prepared_grant_version,requires_review,review_reasons,proposal_id)
      VALUES (${this.workspace},${id},${this.access.actorId},${hash},${
      this.access.actorKind === "owner" ? "owner" : "connector"
    },
        ${this.access.connectionId},${runId},${this.access.grantVersion},${requires},${
      this.sql.array(staged.reasons)
    }::text[],${proposalId})`;
    for (let ordinal = 0; ordinal < effects.length; ordinal++) {
      const effect = effects[ordinal];
      let child: string;
      do {
        child = "exec:" + crypto.randomUUID();
      } while (
        effects.some((e) => e.mutationId === child) ||
        await this.reservedOperation(child) || await this.readReceipt(child)
      );
      const bindingHash = await this.commandHash(effect, effects.length === 1 ? extensions : undefined);
      await this.sql`INSERT INTO next_private.plan_operation_bindings
        (workspace_id,principal_id,mutation_id,plan_id,ordinal,payload_sha256,child_mutation_id)
        VALUES (${this.workspace},${this.access.actorId},${
        String(effect.mutationId)
      },${id},${ordinal},${bindingHash},${child})`;
    }
    return proposalId;
  }
  private async reservedOperation(id: string) {
    const rows = await this
      .sql`SELECT mutation_id FROM next_private.plan_operation_bindings
      WHERE workspace_id=${this.workspace} AND principal_id=${this.access.actorId}
        AND (mutation_id=${id} OR child_mutation_id=${id})`;
    return rows.length > 0;
  }
  private async envelopeAvailable(id: string) {
    if (await this.reservedOperation(id)) mismatch(id);
  }
  async prepare(request: ObjectValue, runId: string | null = null, extensions?: MutationExtensions) {
    if (request.workspaceId !== this.workspace) denied();
    if (runId !== null) {
      const [run] = await this.sql`SELECT connection_id FROM next_private.sync_runs
        WHERE workspace_id=${this.workspace} AND id=${runId} FOR UPDATE`;
      if (!run || (this.access.actorKind === "connector" && run.connection_id !== this.access.connectionId)) denied();
    }
    const baseRequest = runId === null ? request : { runId, ...request };
    const hash = await payloadHash(extensions ? { ...baseRequest, extensions: extensions as unknown as Json } : baseRequest);
    const replay = await this.replay(String(request.mutationId), hash);
    if (replay) {
      return replay.action === "submit_proposal"
        ? {
          status: 202,
          body: await this.policy(String(replay.entityId), replay),
        }
        : {
          status: 200,
          body: {
            record: await this.planRecord(String(replay.entityId), true),
            receipt: replay,
          },
        };
    }
    await this.envelopeAvailable(String(request.mutationId));
    const effects = request.effects as ObjectValue[];
    const staged = await this.stage(effects, this.access, null, false, false, extensions);
    const id = String(request.planId);
    const proposalId = await this.seal(id, effects, staged, request.mutationId, runId, extensions);
    const record = await this.planRecord(id);
    if (proposalId) {
      await this.eventOnly(id, "effect_plan", record);
      const proposal = await this.proposalRecord(proposalId);
      const receipt = await this.record(
        String(request.mutationId),
        "submit_proposal",
        proposalId,
        "proposal",
        0,
        1,
        hash,
        proposal,
        staged.scopes,
      );
      return { status: 202, body: await this.policy(proposalId, receipt) };
    }
    const receipt = await this.record(
      String(request.mutationId),
      "prepare_effect_plan",
      id,
      "effect_plan",
      0,
      1,
      hash,
      record,
      staged.scopes,
    );
    return { status: 200, body: { record, receipt } };
  }
  private async setPlanStatus(id: string, status: string) {
    const plan = await this.loadPlan(id);
    await this.revision(id, Number(plan.revision), {
      mutationId: "plan-state",
      entityId: id,
      expectedRevision: Number(plan.revision),
    });
    await this
      .sql`UPDATE next_private.effect_plans SET status=${status} WHERE workspace_id=${this.workspace} AND id=${id}`;
  }
  private async link(
    id: string,
    receipts: Receipt[],
    principal = this.access.actorId,
  ) {
    for (let i = 0; i < receipts.length; i++) {
      await this
        .sql`INSERT INTO next_private.plan_effect_receipts(workspace_id,plan_id,ordinal,principal_id,mutation_id)
        VALUES (${this.workspace},${id},${i},${principal},${
        String(receipts[i].mutationId)
      })`;
    }
  }
  private async batch(id: string, receipt: Receipt): Promise<ObjectValue> {
    const rows = await this
      .sql`SELECT r.* FROM next_private.plan_effect_receipts p
      JOIN next_private.mutation_receipts r USING(workspace_id,principal_id,mutation_id)
      WHERE p.workspace_id=${this.workspace} AND p.plan_id=${id} ORDER BY p.ordinal`;
    if (!rows.length) invalid("invalid_effect_plan");
    return {
      planId: id,
      receipts: rows.map((r) => this.receipt(r)),
      committedAt: receipt.committedAt,
      planReceipt: receipt,
    };
  }
  async apply(id: string, request: ObjectValue) {
    const hash = await payloadHash({ planId: id, ...request });
    const replay = await this.replay(String(request.mutationId), hash);
    if (replay) {
      return replay.action === "submit_proposal"
        ? {
          status: 202,
          body: await this.policy(String(replay.entityId), replay),
        }
        : { status: 200, body: await this.batch(id, replay) };
    }
    await this.envelopeAvailable(String(request.mutationId));
    const plan = await this.loadPlan(id);
    if (plan.principal_id !== this.access.actorId) denied();
    const origin = await this.origin(plan, String(request.mutationId));
    if (request.expectedRevision !== Number(plan.revision)) {
      conflict({ ...request, entityId: id }, Number(plan.revision));
    }
    if (
      request.payloadSha256 !== plan.payload_sha256 ||
      !["prepared", "awaiting_review"].includes(String(plan.status))
    ) invalid("invalid_effect_plan");
    const staged = await this.stage(plan.effects as ObjectValue[], origin, id);
    if (plan.status === "awaiting_review") {
      return await this.awaitReview(
        id,
        String(request.mutationId),
        hash,
        staged.scopes,
      );
    }
    if (staged.reasons.length || plan.requires_review) {
      invalid("invalid_effect_plan");
    }
    const receipts = await this.persist(staged, origin);
    await this.setPlanStatus(id, "applied");
    await this.link(id, receipts, origin.actorId);
    const receipt = await this.record(
      String(request.mutationId),
      "apply_effect_plan",
      id,
      "effect_plan",
      Number(plan.revision),
      Number(plan.revision) + 1,
      hash,
      await this.planRecord(id),
      staged.scopes,
    );
    return { status: 200, body: await this.batch(id, receipt) };
  }
  private async decisionResult(record: ObjectValue, receipt: Receipt) {
    // Purged proposals retain minimal replay metadata only.
    const effects = record.status === "accepted"
      ? (await this.batch(String(record.planId), receipt)).receipts : [];
    return { status: 200, body: { record, receipt, effects } };
  }

  async decide(id: string, request: ObjectValue) {
    if (this.access.actorKind !== "owner") denied();
    const hash = await payloadHash({ proposalId: id, ...request });
    const replay = await this.replay(String(request.mutationId), hash);
    if (replay) {
      return await this.decisionResult(await this.proposalRecord(id, true), replay);
    }
    await this.envelopeAvailable(String(request.mutationId));
    const proposal = await this.proposalRecord(id);
    if (request.expectedRevision !== proposal.revision) {
      conflict({ ...request, entityId: id }, Number(proposal.revision));
    }
    if (
      proposal.planId !== request.planId ||
      proposal.payloadSha256 !== request.payloadSha256 ||
      proposal.status !== "pending"
    ) invalid("invalid_effect_plan");
    const plan = await this.loadPlan(String(proposal.planId));
    if (
      plan.status !== "awaiting_review" ||
      request.payloadSha256 !== plan.payload_sha256
    ) invalid("invalid_effect_plan");
    const origin = await this.origin(plan, String(request.mutationId));
    let scopes: Scope[];
    if (request.decision === "accept") {
      const staged = await this.stage(
        plan.effects as ObjectValue[],
        origin,
        String(plan.id),
        true,
      );
      scopes = staged.scopes;
      // Explicit owner approval authorizes precisely these effects, retaining origin/protection.
      const receipts = await this.persist(staged, origin);
      await this.link(String(plan.id), receipts, origin.actorId);
    } else {
      const original = await this
        .sql`SELECT DISTINCT s.project_id FROM next_private.mutation_receipt_scopes s
        JOIN next_private.mutation_receipts r USING(workspace_id,principal_id,mutation_id)
        WHERE r.workspace_id=${this.workspace} AND r.entity_id=${id}`;
      scopes = original.map((r) => nullable(r.project_id));
    }
    await this.setPlanStatus(
      String(plan.id),
      request.decision === "accept" ? "applied" : "rejected",
    );
    await this.eventOnly(
      String(plan.id),
      "effect_plan",
      await this.planRecord(String(plan.id)),
    );
    await this.revision(id, Number(proposal.revision), {
      ...request,
      entityId: id,
    });
    await this.sql`UPDATE next_private.proposals SET status=${
      request.decision === "accept" ? "accepted" : "rejected"
    },
      decision_at=${await this
      .now()},approved_by_user_id=${this.access.subjectUserId}::uuid WHERE workspace_id=${this.workspace} AND id=${id}`;
    const record = await this.proposalRecord(id);
    const receipt = await this.record(
      String(request.mutationId),
      "decide_proposal",
      id,
      "proposal",
      Number(proposal.revision),
      Number(proposal.revision) + 1,
      hash,
      record,
      scopes,
    );
    return await this.decisionResult(record, receipt);
  }

  async submitProposal(request: ObjectValue): Promise<{ status: number; body: ObjectValue }> {
    validateSchema(request, "SubmitProposalData");
    if (request.expectedRevision !== 0) invalid();
    if (
      this.access.actorKind === "connector" &&
      !this.access.capabilities.includes("submit_proposals")
    ) {
      denied();
    }
    const hash = await payloadHash(request);
    const replay = await this.replay(String(request.mutationId), hash);
    if (replay) {
      return {
        status: 200,
        body: {
          record: await this.proposalRecord(String(request.proposalId), true),
          receipt: replay,
        },
      };
    }
    await this.envelopeAvailable(String(request.mutationId));
    const proposalId = String(request.proposalId);
    if (await this.entity(proposalId)) {
      throw new DomainError(409, {
        code: "entity_id_conflict",
        mutationId: request.mutationId,
        entityId: proposalId,
        message: "Proposal ID already reserved",
        retryable: false,
      });
    }
    const planId = String(request.planId);
    const plan = await this.loadPlan(planId);
    if (plan.principal_id !== this.access.actorId || plan.connection_id !== this.access.connectionId) denied();
    const origin = await this.origin(plan, String(request.mutationId));
    if (Number(plan.revision) !== Number(request.expectedPlanRevision)) {
      conflict(
        { ...request, entityId: planId, expectedRevision: request.expectedPlanRevision },
        Number(plan.revision),
      );
    }
    if (plan.status === "awaiting_review") {
      throw new DomainError(409, { code: "proposal_exists", message: "Plan already submitted", retryable: false });
    }
    if (plan.status !== "prepared") invalid("invalid_effect_plan");

    const sourceIds = (request.sourceReferenceIds as string[]) ?? [];
    const { scopes } = await this.stage(plan.effects as ObjectValue[], origin, planId);
    for (const srcId of sourceIds) {
      const srcRows = await this.sql`
        SELECT s.*, e.deleted_at FROM next_private.source_refs s
        JOIN next_private.entities e USING(workspace_id, id)
        WHERE s.workspace_id = ${this.workspace} AND s.id = ${srcId} AND e.purged_at IS NULL
      `;
      if (!srcRows.length || srcRows[0].deleted_at) {
        throw new DomainError(404, {
          code: "not_found",
          mutationId: request.mutationId,
          entityId: srcId,
          message: "Source reference not found or deleted",
          retryable: false,
        });
      }
      const src = srcRows[0];
      const target = await this.domain(String(src.target_entity_id));
      if (!target || target.deletedAt) denied();
      let project: Scope;
      if (src.target_entity_type === "project") {
        project = String(src.target_entity_id);
      } else {
        const task = src.target_entity_type === "task" ? target : await this.task(String(target.taskId));
        if (!task || task.deletedAt || !Object.hasOwn(task, "projectId")) denied();
        project = task.projectId as Scope;
      }
      this.projectScope(project);
      scopes.push(project);
    }

    await this.freshEntity(proposalId, "proposal", request.mutationId);
    await this.sql`
      INSERT INTO next_private.proposals(workspace_id, id, plan_id, payload_sha256, status, review_reasons)
      VALUES (${this.workspace}, ${proposalId}, ${planId}, ${String(plan.payload_sha256)}, 'pending', ${this.sql.array((plan.review_reasons as string[]) ?? [])}::text[])
    `;

    for (const srcId of sourceIds) {
      await this.sql`
        INSERT INTO next_private.proposal_sources(workspace_id, proposal_id, source_id)
        VALUES (${this.workspace}, ${proposalId}, ${srcId})
        ON CONFLICT DO NOTHING
      `;
    }

    // Voluntary review changes status, never the sealed policy decision.
    await this.setPlanStatus(planId, "awaiting_review");
    const linked = await this.sql`
      UPDATE next_private.mutation_plan_seals SET proposal_id = ${proposalId}
      WHERE workspace_id = ${this.workspace} AND plan_id = ${planId} AND proposal_id IS NULL
        AND principal_id = ${this.access.actorId} RETURNING plan_id
    `;
    if (linked.length !== 1) invalid("invalid_effect_plan");

    const record = await this.proposalRecord(proposalId);
    const receipt = await this.record(
      String(request.mutationId),
      "submit_proposal",
      proposalId,
      "proposal",
      0,
      1,
      hash,
      record,
      distinct(scopes),
    );
    return { status: 200, body: { record, receipt } };
  }
}
