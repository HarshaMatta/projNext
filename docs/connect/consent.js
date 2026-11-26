import { loadConfig, authorizationId, readStored, startSignIn, gateway, clearSession, handleConsentError, SESSION, OPERATION } from "./client.js";
const message = document.getElementById("message");
const retry = document.getElementById("retry");
function showSavedConnection(provider) {
  message.textContent = ["gemini", "muse"].includes(provider)
    ? `Next saved your approval. If ${provider === "muse" ? "Muse" : "Gemini"} didn’t finish linking, revoke ${provider === "muse" ? "Muse" : "Gemini"} access in Next, unlink Next in ${provider === "muse" ? "Muse" : "Gemini"}, and connect again.`
    : "Next saved the connection. Start a new request from your assistant to finish linking.";
}
function renderManageLink() {
  if (document.getElementById("manage-link")) return;
  const wrapper = document.createElement("p");
  const link = document.createElement("a");
  link.id = "manage-link";
  link.href = "manage.html";
  link.textContent = "Manage assistant access in Next";
  wrapper.append(link);
  document.getElementById("review").before(wrapper);
}

function offerRetry(config, session, id, operation) {
  retry.hidden = false;
  retry.onclick = async () => {
    retry.disabled = true;
    try {
      const result = await gateway(config, session.accessToken, "/consent/" + id + "/approve", operation.body);
      clearSession(sessionStorage);
      retry.hidden = true;
      if (result.redirectUrl) location.replace(result.redirectUrl);
      else showSavedConnection(operation.body.data.provider);
    } catch (error) {
      message.textContent = error.message;
      if (error.code === "consent_restart_required") renderManageLink();
      if (error.status && error.status < 500) retry.hidden = true;
      else retry.disabled = false;
    }
  };
}
try {
  const id = authorizationId(location.search), config = await loadConfig();
  const session = readStored(sessionStorage, SESSION), signin = document.getElementById("signin");
  if (!session) {
    message.textContent = "Sign in with the same account you use in Next.";
    signin.hidden = false;
    signin.onclick = async () => {
      signin.disabled = true;
      try { location.assign(await startSignIn(config, id, sessionStorage)); }
      catch { message.textContent = "Sign-in could not start. Reload this connection request."; signin.disabled = false; }
    };
  } else {
    const details = await gateway(config, session.accessToken, "/consent/" + id).catch((error) => {
      const saved = readStored(sessionStorage, OPERATION);
      if (error.code !== "consent_restart_required" || saved?.id !== id) throw error;
      message.textContent = "If your approval response was interrupted, retry the same connection request.";
      offerRetry(config, session, id, saved);
      return null;
    });
    if (details?.providerRedirectUrl) {
      clearSession(sessionStorage);
      message.textContent = "The provider remembered an earlier authorization. Your Next permissions have not changed. If Next has no active connection, remove the remembered authorization and start a new request.";
      const resume = document.createElement("a"); resume.href = details.providerRedirectUrl; resume.textContent = "Return to your assistant";
      document.getElementById("review").before(resume);
    } else if (details) {
      message.textContent = "Review the access below.";
      document.getElementById("review").hidden = false;
      document.getElementById("client").textContent = details.clientName;
      if (details.provider === "gemini" || details.provider === "muse") {
        const name = details.provider === "muse" ? "Muse" : "Gemini";
        document.getElementById("permissions").textContent =
          `${name} can list, read, create and rename Inbox tasks. Protected titles require approval in Next.`;
      }
      document.getElementById("redirect").textContent = "Returns to: " + new URL(details.registeredRedirectUri).origin;
      document.getElementById("scopes").textContent = "Sign-in scopes: " + details.requestedOAuthScopes.join(", ");
      const approve = document.getElementById("approve"), deny = document.getElementById("deny");
      if (["gemini", "chatgpt", "muse"].includes(details.provider)) {
        approve.textContent = "Connect " + details.clientName;
      }
      document.getElementById("confirm").onchange = (event) => { approve.disabled = !event.target.checked; };
      const decide = async (action) => {
        approve.disabled = true; deny.disabled = true;
        let body;
        if (action === "approve") {
          let operation = readStored(sessionStorage, OPERATION);
          if (!operation || operation.id !== id || operation.body.data.consentNonce !== details.consentNonce) {
            operation = { id, expiresAt: Date.parse(details.expiresAt), body: {
              mutationId: crypto.randomUUID(), workspaceId: details.workspaceId, entityId: crypto.randomUUID(),
              // Older deployed gateways only serve ChatGPT and omit this field.
              action: "create_connection", expectedRevision: 0, data: { provider: details.provider ?? "chatgpt", clientId: details.clientId,
                authorizationRequestId: id, consentNonce: details.consentNonce,
                grant: { capabilities: ["read", "routine_write"], projects: { projectIds: [], includeInbox: true } } } } };
            sessionStorage.setItem(OPERATION, JSON.stringify(operation));
          }
          body = operation.body;
        } else body = { consentNonce: details.consentNonce };
        try {
          const result = await gateway(config, session.accessToken, "/consent/" + id + "/" + action, body);
          clearSession(sessionStorage);
          if (result.redirectUrl) location.replace(result.redirectUrl);
          else showSavedConnection(details.provider);
        } catch (error) {
          if (["gemini", "muse"].includes(details.provider) && error.code === "connection_already_exists") {
            showSavedConnection(details.provider);
          } else {
            message.textContent = error.message;
            if (error.code === "consent_restart_required") {
              document.getElementById("review").hidden = true;
              renderManageLink();
            }
          }
          if (action === "approve" && (!error.status || error.status >= 500)) {
            document.getElementById("review").hidden = true;
            offerRetry(config, session, id, { body });
          }
        }
      }
      approve.onclick = () => decide("approve"); deny.onclick = () => decide("deny");
    }
  }
} catch (error) {
  const outcome = handleConsentError(error, sessionStorage);
  message.textContent = outcome.message;
  if (outcome.showManageLink) renderManageLink();
}
