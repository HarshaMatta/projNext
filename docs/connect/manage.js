import { gateway, loadConfig, readStored, SESSION, startSignIn } from "./client.js";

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
  const { items } = await gateway(config, owner, "/connections?workspaceId=" + encodeURIComponent(workspace.id) + "&limit=500");
  const active = items.filter((item) => item.provider === "gemini" && item.status === "active");
  message.textContent = active.length ? "Gemini has access to your Next Inbox." : "Gemini has no active access to your Next Inbox.";
  for (const connection of active) {
    const row = document.createElement("li");
    const button = document.createElement("button");
    const body = {
      mutationId: crypto.randomUUID(), workspaceId: workspace.id, entityId: connection.id,
      action: "revoke_connection", expectedRevision: connection.revision,
    };
    button.type = "button";
    button.textContent = "Revoke Gemini access";
    button.onclick = async () => {
      button.disabled = true;
      try {
        await gateway(config, owner, "/connections/" + encodeURIComponent(connection.id), body, "DELETE");
        row.remove();
        message.textContent = list.childElementCount ? "One Gemini connection was revoked." : "Gemini access was revoked.";
      } catch (error) {
        if (error.status === 401) {
          sessionStorage.removeItem(SESSION);
          await loadConnections(config);
        } else if (error.status === 409 || error.status === 404) {
          button.textContent = "Reload Gemini connections";
          button.onclick = () => location.reload();
          message.textContent = "This connection changed. Reload to check its current status.";
          button.disabled = false;
        } else {
          message.textContent = "Access could not be confirmed as revoked. Retry the request.";
          button.disabled = false;
        }
      }
    };
    row.append(button);
    list.append(row);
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
