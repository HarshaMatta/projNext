import {
  assistantConnections,
  pendingAssistantSignIns,
  finishAssistantRevocation,
} from "./assistant-access.js";

export const geminiConnections = assistantConnections;

export function pendingGeminiSignIns(config, token, connections, fetcher = fetch) {
  return pendingAssistantSignIns(config, token, connections, "gemini", fetcher);
}

export function finishGeminiRevocation(config, token, workspaceId, clientId, fetcher = fetch) {
  return finishAssistantRevocation(config, token, workspaceId, clientId, "gemini", fetcher);
}
