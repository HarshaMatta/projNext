import { AuthorizationError, createAuthenticator } from "./auth.ts";
import { DomainError, invalid } from "./domain_error.ts";
import {
  object,
  strictJson,
  validateMutation,
  validatePlan,
  validateSchema,
} from "./mutation_json.ts";
import { PostgresAuthTransaction } from "./postgres_auth.ts";
import { TaskMutationEngine } from "./task_mutations.ts";
import { PLANNING_VERSION_HEADER, planningPatch, requestsPlanning } from "./project_planning.ts";
import { handleReportRunOutcome, handleStartRun } from "./runs_endpoints.ts";

export function isMutationRoute(request: Request): boolean {
  const path = new URL(request.url).pathname;
  return request.method === "POST" &&
      (path === "/v2/mutations" || path === "/v2/sync/push" || path === "/v2/effect-plans" ||
        path === "/v2/proposals" || path === "/v2/runs" ||
        /^\/v2\/effect-plans\/[^/]+\/apply$/.test(path) ||
        /^\/v2\/proposals\/[^/]+\/decision$/.test(path) ||
        /^\/v2\/tasks\/[^/]+\/sources$/.test(path) ||
        /^\/v2\/runs\/[^/]+\/effect-plan$/.test(path)) ||
    request.method === "PATCH" && /^\/v2\/runs\/[^/]+$/.test(path) ||
    request.method === "PUT" && /^\/v2\/tasks\/[^/]+\/protection$/.test(path);
}

/** Mounted by the existing gateway; all error rendering occurs after rollback. */
export function createMutationRouter(
  authenticator: ReturnType<typeof createAuthenticator>,
) {
  return async (request: Request): Promise<Response> => {
    const headers: Record<string, string> = { "Cache-Control": "no-store" };
    try {
      if (!isMutationRoute(request)) {
        return Response.json({
          code: "not_found",
          message: "Route not found",
          retryable: false,
        }, { status: 404, headers });
      }
      const identity = await authenticator.authenticate(request);
      const planning = requestsPlanning(request);
      if (planning && (new URL(request.url).pathname !== "/v2/sync/push" ||
          request.headers.get("X-Next-Sync-Version") !== "2")) invalid("unsupported_content_version");
      let text: string;
      try {
        text = new TextDecoder("utf-8", { fatal: true }).decode(
          await request.arrayBuffer(),
        );
      } catch {
        invalid();
      }
      const body = object(strictJson(text));
      const path = new URL(request.url).pathname;
      const plan = /^\/v2\/effect-plans\/([^/]+)\/apply$/.exec(path);
      const proposal = /^\/v2\/proposals\/([^/]+)\/decision$/.exec(path);
      const protection = /^\/v2\/tasks\/([^/]+)\/protection$/.exec(path);
      const taskSources = /^\/v2\/tasks\/([^/]+)\/sources$/.exec(path);
      const runOutcome = /^\/v2\/runs\/([^/]+)$/.exec(path);
      const runPlan = /^\/v2\/runs\/([^/]+)\/effect-plan$/.exec(path);
      const pathId = plan?.[1] ?? proposal?.[1] ?? protection?.[1] ?? taskSources?.[1] ?? runOutcome?.[1] ?? runPlan?.[1];
      if (pathId && !/^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$/.test(pathId)) {
        invalid();
      }
      if (path === "/v2/effect-plans") validatePlan(body);
      else if (path === "/v2/proposals") validateSchema(body, "SubmitProposalData");
      else if (path === "/v2/runs") validateSchema(body, "StartRunData");
      else if (runOutcome) validateSchema(body, "RunOutcomeData");
      else if (runPlan) validatePlan(body);
      else if (plan) validateSchema(body, "ApplyPlanData");
      else if (proposal) validateSchema(body, "ProposalDecisionData");
      else {
        if (!planning || !planningPatch(body)) validateMutation(body);
        if (
          protection &&
          (body.action !== "set_field_protection" || body.entityId !== pathId)
        ) invalid();
        if (
          taskSources &&
          (body.action !== "add_source_reference" ||
            object(body.data).entityId !== pathId ||
            object(body.data).entityType !== "task")
        ) invalid();
      }
      const selector = request.headers.get("X-Effect-Plan-Id");
      if (
        selector !== null &&
        !/^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$/.test(selector)
      ) invalid("invalid_effect_plan");

      // A sealed plan can include new identities. As for apply, the engine
      // checks capability, origin and all scopes under the mutation lock.
      const actionName = (proposal || protection || planning) ? "owner" : "list";
      const resourceIds = taskSources ? [taskSources[1]] : undefined;

      const result = await authenticator.withAuthorization(identity, {
        // Service derives and checks every current/staged reference after taking the
        // workspace lock. A client never supplies this AccessRequest or its action.
        action: actionName,
        mutation: true,
        ...(resourceIds ? { resourceIds } : {}),
        ...(body.workspaceId !== undefined
          ? { selectedWorkspaceId: String(body.workspaceId) }
          : {}),
      }, async (access, tx) => {
        if (!(tx instanceof PostgresAuthTransaction)) {
          throw new AuthorizationError("authorization_unavailable", 503);
        }
        const engine = new TaskMutationEngine(tx, access);
        if (path === "/v2/effect-plans") return await engine.prepare(body);
        if (runPlan) return await engine.prepare(body, runPlan[1]);
        if (path === "/v2/proposals") return await engine.submitProposal(body);
        if (path === "/v2/runs") return await handleStartRun(body, access, tx);
        if (runOutcome) return await handleReportRunOutcome(runOutcome[1], body, access, tx);
        if (plan) return await engine.apply(pathId!, body);
        if (proposal) return await engine.decide(pathId!, body);
        const result = await engine.mutate(body, selector, planning);
        if (path === "/v2/sync/push" || path === "/v2/mutations") return request.headers.get("X-Next-Sync-Version") === "2" ? await engine.canonicalDomainResult(result, planning) : await engine.canonicalTaskResult(result);
        return result;
      });
      if (planning) headers[PLANNING_VERSION_HEADER] = "1";
      return Response.json(result.body, { status: result.status, headers });
    } catch (error) {
      if (error instanceof DomainError) {
        return Response.json(error.body, { status: error.status, headers });
      }
      const denied = error instanceof AuthorizationError
        ? error
        : new AuthorizationError("authorization_unavailable", 503);
      return Response.json({
        code: denied.status === 401
          ? "unauthenticated"
          : denied.status === 503
          ? "temporarily_unavailable"
          : denied.code,
        message: denied.message,
        retryable: denied.status === 503,
      }, {
        status: denied.status,
        headers: {
          ...headers,
          ...(denied.status === 401 ? { "WWW-Authenticate": "Bearer" } : {}),
        },
      });
    }
  };
}
