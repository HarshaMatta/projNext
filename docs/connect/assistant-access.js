import { gateway } from "./client.js";

const PROVIDER_NAMES = {
  chatgpt: "ChatGPT",
  gemini: "Gemini",
  muse: "Muse",
};

function providerTitle(provider) {
  return PROVIDER_NAMES[provider] || (typeof provider === "string" ? provider.charAt(0).toUpperCase() + provider.slice(1) : "assistant");
}

export async function assistantConnections(config, token, workspaceId, fetcher = fetch) {
  const { items } = await gateway(config, token,
    "/connections?workspaceId=" + encodeURIComponent(workspaceId) + "&limit=500", undefined, "GET", fetcher);
  if (!Array.isArray(items)) throw new Error("Could not load assistant connections.");
  return items;
}

export function revokedClientIds(connections, provider) {
  // The gateway list is capped. A full result cannot prove the absence of an active grant.
  if (connections.length >= 500) return [];
  const active = new Set(connections.filter((item) => item.status === "active").map((item) => item.clientId));
  return [...new Set(connections.filter((item) => item.provider === provider && item.status === "revoked" &&
    typeof item.clientId === "string" && /^[a-f\d]{8}(?:-[a-f\d]{4}){3}-[a-f\d]{12}$/i.test(item.clientId) &&
    !active.has(item.clientId)).map((item) => item.clientId))];
}

async function authGrantRequest(config, token, fetcher, clientId, provider) {
  const title = providerTitle(provider);
  const url = new URL("/auth/v1/user/oauth/grants", config.supabaseUrl);
  if (clientId) url.searchParams.set("client_id", clientId);
  const response = await fetcher(url, { method: clientId ? "DELETE" : "GET", credentials: "omit", redirect: "error",
    headers: { apikey: config.publishableKey, Authorization: "Bearer " + token } });
  if (!response.ok) throw Object.assign(new Error(`Could not check or clear ${title} sign-in.`), { status: response.status });
  if (clientId) return;
  const grants = await response.json();
  if (!Array.isArray(grants) || grants.some((grant) => typeof grant?.client?.id !== "string")) {
    throw new Error("Unexpected OAuth grant response.");
  }
  return grants;
}

export async function pendingAssistantSignIns(config, token, connections, provider, fetcher = fetch) {
  const candidates = revokedClientIds(connections, provider);
  if (!candidates.length) return [];
  const grants = await authGrantRequest(config, token, fetcher, undefined, provider);
  return candidates.filter((id) => grants.some((grant) => grant.client.id === id));
}

export async function finishAssistantRevocation(config, token, workspaceId, clientId, provider, fetcher = fetch) {
  const connections = await assistantConnections(config, token, workspaceId, fetcher);
  const title = providerTitle(provider);
  if (!revokedClientIds(connections, provider).includes(clientId)) {
    throw Object.assign(new Error(`The ${title} connection changed. Reload before trying again.`), { code: `${provider}_connection_changed` });
  }
  const pending = await pendingAssistantSignIns(config, token, connections, provider, fetcher);
  if (pending.includes(clientId)) await authGrantRequest(config, token, fetcher, clientId, provider);
}
