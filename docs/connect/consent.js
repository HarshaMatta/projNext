import { loadConfig, authorizationId, readStored, gateway, clearApprovalState, clearSession, handleConsentError, SESSION, OPERATION } from "./client.js";
import { createAuthControls } from "./auth-ui.js";
const message = document.getElementById("message");
const retry = document.getElementById("retry");
const review = document.getElementById("review");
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
  review.before(wrapper);
}
let authControls = null;
function presentConsentFailure(error, config, id) {
  const outcome = handleConsentError(error, sessionStorage);
  message.textContent = outcome.message;
  if (outcome.showManageLink) renderManageLink();
  if (error?.status === 401 || (error?.code === "consent_restart_required" && !outcome.preserveSession)) {
    review.hidden = true;
    retry.hidden = true;
    if (config && id && authControls) authControls.enableSignIn(config);
  }
  return outcome;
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
      if (error.status && error.status < 500) {
        retry.hidden = true;
        presentConsentFailure(error, config, id);
      } else {
        message.textContent = error.message;
        retry.disabled = false;
      }
    }
  };
}
async function loadConsentRequest(config, id) {
  const session = readStored(sessionStorage, SESSION);
  if (!session) {
    message.textContent = "Sign in with the same account you use in Next.";
    authControls.enableSignIn(config);
    return;
  }
  authControls.setSignedIn(config);
  const details = await gateway(config, session.accessToken, "/consent/" + id).catch((error) => {
    const saved = readStored(sessionStorage, OPERATION);
    if (error.code !== "consent_restart_required" || saved?.id !== id) throw error;
    message.textContent = "If your approval response was interrupted, retry the same connection request.";
    offerRetry(config, session, id, saved);
    return null;
  });
  if (details?.providerRedirectUrl) {
    clearSession(sessionStorage);
    authControls.enableSignIn(config);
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
    const confirmBox = document.getElementById("confirm");
    confirmBox.checked = false;
    approve.disabled = true;
    deny.disabled = false;
    if (["gemini", "chatgpt", "muse"].includes(details.provider)) {
      approve.textContent = "Connect " + details.clientName;
    }
    confirmBox.onchange = (event) => { approve.disabled = !event.target.checked; };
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
          clearApprovalState(sessionStorage);
          review.hidden = true;
          showSavedConnection(details.provider);
        } else if (action === "approve" && (!error.status || error.status >= 500)) {
          message.textContent = error.message;
          review.hidden = true;
          offerRetry(config, session, id, { body });
        } else {
          review.hidden = true;
          presentConsentFailure(error, config, id);
        }
      }
    };
    approve.onclick = () => decide("approve"); deny.onclick = () => decide("deny");
  }
}
let activeConfig = null;
let activeId = null;
try {
  const id = authorizationId(location.search), config = await loadConfig();
  activeId = id;
  activeConfig = config;
  authControls = createAuthControls({
    authorizationId: id,
    messageEl: message,
    onSignedIn: (cfg) => loadConsentRequest(cfg, id),
    onSignedOut: (cfg) => {
      review.hidden = true;
      retry.hidden = true;
      message.textContent = "Signed out of this browser tab. Sign in to continue.";
      if (cfg) authControls.enableSignIn(cfg);
    },
  });
  await loadConsentRequest(config, id);
} catch (error) {
  presentConsentFailure(error, activeConfig, activeId);
}
