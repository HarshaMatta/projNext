import { gateway } from "./client.js";

export async function geminiConnections(config, token, workspaceId, fetcher = fetch) {
  const { items } = await gateway(config, token,
    "/connections?workspaceId=" + encodeURIComponent(workspaceId) + "&limit=500", undefined, "GET", fetcher);
  if (!Array.isArray(items)) throw new Error("Could not load Gemini connections.");
  return items;
}

function revokedClientIds(connections) {
  // The gateway list is capped. A full result cannot prove the absence of an active grant.
  if (connections.length >= 500) return [];
  const active = new Set(connections.filter((item) => item.status === "active").map((item) => item.clientId));
  return [...new Set(connections.filter((item) => item.provider === "gemini" && item.status === "revoked" &&
    typeof item.clientId === "string" && /^[a-f\d]{8}(?:-[a-f\d]{4}){3}-[a-f\d]{12}$/i.test(item.clientId) &&
    !active.has(item.clientId)).map((item) => item.clientId))];
}

async function authGrantRequest(config, token, fetcher, clientId) {
  const url = new URL("/auth/v1/user/oauth/grants", config.supabaseUrl);
  if (clientId) url.searchParams.set("client_id", clientId);
  const response = await fetcher(url, { method: clientId ? "DELETE" : "GET", credentials: "omit", redirect: "error",
    headers: { apikey: config.publishableKey, Authorization: "Bearer " + token } });
  if (!response.ok) throw Object.assign(new Error("Could not check or clear Gemini sign-in."), { status: response.status });
  if (clientId) return;
  const grants = await response.json();
  if (!Array.isArray(grants) || grants.some((grant) => typeof grant?.client?.id !== "string")) {
    throw new Error("Unexpected OAuth grant response.");
  }
  return grants;
}

export async function pendingGeminiSignIns(config, token, connections, fetcher = fetch) {
  const candidates = revokedClientIds(connections);
  if (!candidates.length) return [];
  const grants = await authGrantRequest(config, token, fetcher);
  return candidates.filter((id) => grants.some((grant) => grant.client.id === id));
}

export async function finishGeminiRevocation(config, token, workspaceId, clientId, fetcher = fetch) {
  const connections = await geminiConnections(config, token, workspaceId, fetcher);
  if (!revokedClientIds(connections).includes(clientId)) {
    throw Object.assign(new Error("The Gemini connection changed. Reload before trying again."), { code: "gemini_connection_changed" });
  }
  const pending = await pendingGeminiSignIns(config, token, connections, fetcher);
  if (pending.includes(clientId)) await authGrantRequest(config, token, fetcher, clientId);
}
