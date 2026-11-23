import { gateway, loadConfig, readStored, SESSION, startSignIn } from "./client.js";
import { finishGeminiRevocation, geminiConnections, pendingGeminiSignIns } from "./gemini-access.js";

const message = document.getElementById("message");
const signIn = document.getElementById("signin");
const list = document.getElementById("connections");
const session = () => readStored(sessionStorage, SESSION);

async function loadConnections(config) {
  list.replaceChildren();
  const currentSession = session();
  if (!currentSession) {
    message.textContent = "Sign in with the Apple account you use in Next.";
    signIn.hidden = false;
    return;
  }
  const owner = currentSession.accessToken;
  const { workspace } = await gateway(config, owner, "/me");
  const items = await geminiConnections(config, owner, workspace.id);
  const active = items.filter((item) => item.provider === "gemini" && item.status === "active");
  let activeRemaining = active.length;
  message.textContent = active.length ? "Gemini has access to your Next Inbox." : "Gemini has no active access to your Next Inbox.";

  function addButton(clientId, connection) {
    const row = document.createElement("li");
    const button = document.createElement("button");
    const body = connection && {
      mutationId: crypto.randomUUID(), workspaceId: workspace.id, entityId: connection.id,
      action: "revoke_connection", expectedRevision: connection.revision,
    };
    let nextRevoked = !connection;
    button.type = "button";
    button.textContent = nextRevoked ? "Clear previous Gemini sign-in" : "Revoke Gemini access";
    button.onclick = async () => {
      button.disabled = true;
      try {
        if (!nextRevoked) {
          await gateway(config, owner, "/connections/" + encodeURIComponent(connection.id), body, "DELETE");
          nextRevoked = true;
          activeRemaining--;
        }
        await finishGeminiRevocation(config, owner, workspace.id, clientId);
      } catch (error) {
        if (error.status === 401) {
          sessionStorage.removeItem(SESSION);
          await loadConnections(config);
        } else if (error.code === "gemini_connection_changed" || (!nextRevoked && (error.status === 409 || error.status === 404))) {
          button.textContent = "Reload Gemini connections";
          button.onclick = () => location.reload();
          message.textContent = "This connection changed. Reload to check its current status.";
          button.disabled = false;
        } else if (nextRevoked) {
          button.textContent = "Retry clearing Gemini sign-in";
          message.textContent = "Next Inbox access was revoked. Clear the previous Gemini sign-in to reconnect.";
          button.disabled = false;
        } else {
          message.textContent = "Access could not be confirmed as revoked. Retry the request.";
          button.disabled = false;
        }
        return;
      }
      row.remove();
      if (!connection) message.textContent = "Previous Gemini sign-in cleared. You can reconnect from Gemini.";
      else if (activeRemaining) message.textContent = "One Gemini connection was revoked. Other connections remain active.";
      else message.textContent = "Gemini access was revoked. You can reconnect from Gemini.";
    };
    row.append(button);
    list.append(row);
  }
  for (const connection of active) addButton(connection.clientId, connection);
  try {
    const pending = await pendingGeminiSignIns(config, owner, items);
    for (const clientId of pending) addButton(clientId, null);
    if (pending.length && !active.length) message.textContent = "Clear the previous Gemini sign-in to reconnect.";
  } catch (error) {
    if (error.status === 401) throw error;
    if (!active.length) message.textContent = "Next Inbox access is revoked. Reload to check the previous Gemini sign-in.";
  }
}

try {
  const config = await loadConfig();
  signIn.onclick = async () => {
    signIn.disabled = true;
    try {
      location.assign(await startSignIn(config, null, sessionStorage));
    } catch {
      message.textContent = "Sign-in could not start. Try again.";
      signIn.disabled = false;
    }
  };
  await loadConnections(config);
} catch (error) {
  if (error.status === 401) {
    sessionStorage.removeItem(SESSION);
    signIn.hidden = false;
    message.textContent = "Your Next sign-in expired. Sign in again to see Gemini access.";
  } else {
    message.textContent = "Could not load Gemini connections. Reload this page to try again.";
  }
}
