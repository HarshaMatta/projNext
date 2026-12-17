import { planningControls, taskDecisions } from "./planning.js";
import { gateway, loadConfig, readStored, SESSION } from "./client.js";
import { createAuthControls } from "./auth-ui.js";
import { assistantConnections, finishAssistantRevocation, pendingAssistantSignIns } from "./assistant-access.js";

const message = document.getElementById("message");
const list = document.getElementById("connections");
const session = () => readStored(sessionStorage, SESSION);

const SUPPORTED_PROVIDERS = ["chatgpt", "gemini", "muse"];
function providerTitle(provider) {
  if (provider === "chatgpt") return "ChatGPT";
  return provider === "muse" ? "Muse" : "Gemini";
}

let authControls = null;

async function loadConnections(config) {
  list.replaceChildren();
  const currentSession = session();
  if (!currentSession) {
    message.textContent = "Sign in with the Apple or reviewer account you use in Next.";
    authControls.enableSignIn(config);
    return;
  }
  authControls.setSignedIn(config);
  const owner = currentSession.accessToken;
  const { workspace } = await gateway(config, owner, "/me");
  const items = await assistantConnections(config, owner, workspace.id);
  const active = items.filter((item) => SUPPORTED_PROVIDERS.includes(item.provider) && item.status === "active");
  let activeRemaining = active.length;

  function updateActiveMessage() {
    if (!activeRemaining) {
      message.textContent = "No active assistant access to your Next Inbox.";
    } else {
      const activeProviders = [...new Set(active.map((item) => item.provider))];
      if (activeProviders.length === 1) {
        message.textContent = `${providerTitle(activeProviders[0])} has access to your Next Inbox.`;
      } else {
        const names = activeProviders.map(providerTitle);
        message.textContent = `${names.join(", ")} have access to your Next Inbox.`;
      }
    }
  }
  updateActiveMessage();

  function addButton(clientId, connection, provider) {
    const row = document.createElement("li");
    const button = document.createElement("button");
    const title = providerTitle(provider);
    const body = connection && {
      mutationId: crypto.randomUUID(), workspaceId: workspace.id, entityId: connection.id,
      action: "revoke_connection", expectedRevision: connection.revision,
    };
    let nextRevoked = !connection;
    button.type = "button";
    button.textContent = nextRevoked ? `Clear previous ${title} sign-in` : `Revoke ${title} access`;
    button.onclick = async () => {
      button.disabled = true;
      try {
        if (!nextRevoked) {
          await gateway(config, owner, "/connections/" + encodeURIComponent(connection.id), body, "DELETE");
          nextRevoked = true;
          activeRemaining--;
        }
        await finishAssistantRevocation(config, owner, workspace.id, clientId, provider);
      } catch (error) {
        if (error.status === 401) {
          sessionStorage.removeItem(SESSION);
          await loadConnections(config);
        } else if (error.code === `${provider}_connection_changed` || (!nextRevoked && (error.status === 409 || error.status === 404))) {
          button.textContent = `Reload ${title} connections`;
          button.onclick = () => location.reload();
          message.textContent = "This connection changed. Reload to check its current status.";
          button.disabled = false;
        } else if (nextRevoked) {
          button.textContent = `Retry clearing ${title} sign-in`;
          message.textContent = `Next Inbox access was revoked. Clear the previous ${title} sign-in to reconnect.`;
          button.disabled = false;
        } else {
          message.textContent = "Access could not be confirmed as revoked. Retry the request.";
          button.disabled = false;
        }
        return;
      }
      row.remove();
      if (!connection) message.textContent = `Previous ${title} sign-in cleared. You can reconnect from ${title}.`;
      else if (activeRemaining) message.textContent = `One ${title} connection was revoked. Other connections remain active.`;
      else message.textContent = `${title} access was revoked. You can reconnect from ${title}.`;
    };
    row.append(button);
    if (connection && provider === "chatgpt" && window.top === window.self) {
      row.append(planningControls(config, owner, connection), taskDecisions(config, owner, connection));
    }
    list.append(row);
  }

  for (const connection of active) addButton(connection.clientId, connection, connection.provider);
  try {
    let anyPending = false;
    for (const provider of SUPPORTED_PROVIDERS) {
      const pending = await pendingAssistantSignIns(config, owner, items, provider);
      if (pending.length) anyPending = true;
      for (const clientId of pending) addButton(clientId, null, provider);
    }
    if (anyPending && !active.length) message.textContent = "Clear the previous assistant sign-in to reconnect.";
  } catch (error) {
    if (error.status === 401) throw error;
    if (!active.length) message.textContent = "Next Inbox access is revoked. Reload to check the previous assistant sign-in.";
  }
}

let activeConfig = null;
try {
  const config = await loadConfig();
  activeConfig = config;
  authControls = createAuthControls({
    messageEl: message,
    onSignedIn: (cfg) => loadConnections(cfg),
    onSignedOut: (cfg) => {
      list.replaceChildren();
      message.textContent = "Signed out of this browser tab. Sign in to view connections.";
      if (cfg) authControls.enableSignIn(cfg);
    },
  });
  await loadConnections(config);
} catch (error) {
  if (error.status === 401) {
    sessionStorage.removeItem(SESSION);
    if (activeConfig && authControls) authControls.enableSignIn(activeConfig);
    message.textContent = "Your Next sign-in expired. Sign in again to see assistant access.";
  } else {
    message.textContent = "Could not load assistant connections. Reload this page to try again.";
  }
}
