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

export function isMutationRoute(request: Request): boolean {
  const path = new URL(request.url).pathname;
  return request.method === "POST" &&
      (path === "/v2/mutations" || path === "/v2/sync/push" ||
        path === "/v2/effect-plans" ||
        /^\/v2\/effect-plans\/[^/]+\/apply$/.test(path) ||
        /^\/v2\/proposals\/[^/]+\/decision$/.test(path)) ||
    request.method === "PUT" && /^\/v2\/tasks\/[^/]+\/protection$/.test(path);
}

/** Mounted by the existing gateway; all error rendering occurs after rollback. */
export function createMutationRouter(
  authenticator: ReturnType<typeof createAuthenticator>,
) {
  return async (request: Request): Promise<Response> => {
    const headers = { "Cache-Control": "no-store" };
    try {
      if (!isMutationRoute(request)) {
        return Response.json({
          code: "not_found",
          message: "Route not found",
          retryable: false,
        }, { status: 404, headers });
      }
      const identity = await authenticator.authenticate(request);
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
      const pathId = plan?.[1] ?? proposal?.[1] ?? protection?.[1];
      if (pathId && !/^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$/.test(pathId)) {
        invalid();
      }
      if (path === "/v2/effect-plans") validatePlan(body);
      else if (plan) validateSchema(body, "ApplyPlanData");
      else if (proposal) validateSchema(body, "ProposalDecisionData");
      else {
        validateMutation(body);
        if (
          protection &&
          (body.action !== "set_field_protection" || body.entityId !== pathId)
        ) invalid();
      }
      const selector = request.headers.get("X-Effect-Plan-Id");
      if (
        selector !== null &&
        !/^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$/.test(selector)
      ) invalid("invalid_effect_plan");
      const result = await authenticator.withAuthorization(identity, {
        // Service derives and checks every current/staged reference after taking the
        // workspace lock. A client never supplies this AccessRequest or its action.
        action: proposal || protection ? "owner" : "list",
        mutation: true,
        ...(body.workspaceId !== undefined
          ? { selectedWorkspaceId: String(body.workspaceId) }
          : {}),
      }, async (access, tx) => {
        if (!(tx instanceof PostgresAuthTransaction)) {
          throw new AuthorizationError("authorization_unavailable", 503);
        }
        const engine = new TaskMutationEngine(tx, access);
        if (path === "/v2/effect-plans") return await engine.prepare(body);
        if (plan) return await engine.apply(pathId!, body);
        if (proposal) return await engine.decide(pathId!, body);
        return await engine.mutate(body, selector);
      });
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
