import { AuthorizationError, type createAuthenticator } from "./auth.ts";
import { DomainError, invalid } from "./domain_error.ts";
import { PostgresAuthTransaction } from "./postgres_auth.ts";
import { createMutationRouter } from "./mutation_endpoints.ts";
import { object, strictJson, payloadHash } from "./mutation_json.ts";
import { readDomainRecord, visibleDomainIds } from "./domain_sync.ts";

const ID = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$/;
export function isDomainRoute(request: Request) {
  return /^\/v2\/(?:projects(?:\/[^/]+(?:\/deletion-preview)?)?|tasks\/[^/]+\/sessions|sessions\/[^/]+|trash\/(?:projects|sessions)\/[^/]+\/restore)$/.test(new URL(request.url).pathname);
}

export function createDomainRouter(auth: ReturnType<typeof createAuthenticator>) {
  const mutate = createMutationRouter(auth);
  return async (request: Request): Promise<Response> => {
    const url = new URL(request.url);
    try {
      const match = /^\/v2\/(projects|sessions)\/([^/]+)(\/deletion-preview)?$/.exec(url.pathname);
      const parent = /^\/v2\/tasks\/([^/]+)\/sessions$/.exec(url.pathname);
      const restore = /^\/v2\/trash\/(projects|sessions)\/([^/]+)\/restore$/.exec(url.pathname);
      const id = match?.[2] ?? parent?.[1] ?? restore?.[2];
      if (id && !ID.test(id)) invalid();
      if (restore && request.method !== "POST") invalid();
      if (request.method !== "GET") {
        const allowed = restore ? ["POST"] : match?.[3] ? [] : match ? ["PATCH", "DELETE"] : ["POST"];
        if (!allowed.includes(request.method)) invalid();
        const text = await request.text();
        const body = object(strictJson(text));
        const action = restore ? "restore_" + (restore[1] === "projects" ? "project" : "session")
          : (request.method === "DELETE" ? "delete_" : request.method === "PATCH" ? "update_" : "create_") +
            (url.pathname.startsWith("/v2/projects") ? "project" : "session");
        if (body.action !== action || (match && body.entityId !== id) || (restore && body.entityId !== id) ||
          (parent && object(body.data).taskId !== id)) invalid();
        const target = new URL(request.url); target.pathname = "/v2/mutations";
        return await mutate(new Request(target, { method: "POST", headers: request.headers, body: text }));
      }
      const workspace = url.searchParams.get("workspaceId");
      if (!workspace || !ID.test(workspace)) invalid();
      const preview = !!match?.[3];
      return await auth.protect(() => ({ action: "owner",
        selectedWorkspaceId: workspace, ...(id ? { resourceIds: [id] } : {}) }), async (_request, access, raw) => {
        if (!(raw instanceof PostgresAuthTransaction)) throw new AuthorizationError("authorization_unavailable", 503);
        if (preview) {
          const project = await readDomainRecord(raw, id!);
          if (!project || project.deletedAt || project.notesMarkdown === undefined) throw new AuthorizationError("forbidden", 403);
          const tasks = await raw.sql`SELECT t.id,e.revision FROM next_private.tasks t JOIN next_private.entities e USING(workspace_id,id)
            WHERE t.workspace_id=${workspace} AND t.project_id=${id!} AND e.deleted_at IS NULL ORDER BY t.id`;
          const sessions = await raw.sql`SELECT s.id FROM next_private.work_sessions s JOIN next_private.entities e USING(workspace_id,id)
            JOIN next_private.tasks t ON t.workspace_id=s.workspace_id AND t.id=s.task_id
            WHERE s.workspace_id=${workspace} AND t.project_id=${id!} AND e.deleted_at IS NULL ORDER BY s.id`;
          const impact = { projectId: id!, projectRevision: project.revision, taskIds: tasks.map(t => t.id),
            taskRevisions: Object.fromEntries(tasks.map(t => [t.id, Number(t.revision)])), sessionIds: sessions.map(s => s.id) };
          return Response.json({ ...impact, impactHash: await payloadHash(impact) }, { headers: { "Cache-Control": "no-store" } });
        }
        if (match) {
          const record = await readDomainRecord(raw, id!);
          if (!record || record.deletedAt || (match[1] === "projects" ? record.notesMarkdown === undefined : record.timing === undefined)) throw new AuthorizationError("forbidden", 403);
          return Response.json(record, { headers: { "Cache-Control": "no-store" } });
        }
        const limit = Number(url.searchParams.get("limit") ?? "100"), after = url.searchParams.get("pageToken");
        if (!Number.isSafeInteger(limit) || limit < 1 || limit > 500 || (after && !ID.test(after))) invalid();
        const rows = await visibleDomainIds(raw, access, [parent ? "work_session" : "project"]);
        const records = [];
        for (const row of rows) {
          if (after && row.id <= after) continue;
          const record = await readDomainRecord(raw, row.id);
          if (record && (!parent || record.taskId === id)) records.push(record);
          if (records.length > limit) break;
        }
        const items = records.slice(0, limit);
        return Response.json({ items, nextPageToken: records.length > limit ? items.at(-1)!.id : null }, { headers: { "Cache-Control": "no-store" } });
      })(request);
    } catch (error) {
      const status = error instanceof DomainError ? error.status : error instanceof AuthorizationError ? error.status : error instanceof SyntaxError ? 400 : 503;
      const code = error instanceof DomainError ? error.body.code : error instanceof AuthorizationError ? error.code : status === 400 ? "invalid_request" : "temporarily_unavailable";
      return Response.json({ code, retryable: status === 503 }, { status, headers: { "Cache-Control": "no-store" } });
    }
  };
}
