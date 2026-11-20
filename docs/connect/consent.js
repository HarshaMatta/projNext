import { loadConfig, authorizationId, readStored, startSignIn, gateway, clearSession, SESSION, OPERATION } from "./client.js";
const message = document.getElementById("message");
try {
  const id = authorizationId(location.search), config = await loadConfig();
  const session = readStored(sessionStorage, SESSION), signin = document.getElementById("signin");
  if (!session) {
    message.textContent = "Sign in to the same Next account you use on your iPhone.";
    signin.hidden = false;
    signin.onclick = async () => {
      signin.disabled = true;
      try { location.assign(await startSignIn(config, id, sessionStorage)); }
      catch { message.textContent = "Sign-in could not start. Reload this connection request."; signin.disabled = false; }
    };
  } else {
    const details = await gateway(config, session.accessToken, "/consent/" + id);
    if (details.providerRedirectUrl) {
      clearSession(sessionStorage);
      message.textContent = "The provider remembered an earlier authorization. Your Next permissions have not changed. If Next has no active connection, remove the remembered authorization and start a new request.";
      const resume = document.createElement("a"); resume.href = details.providerRedirectUrl; resume.textContent = "Return to ChatGPT";
      document.getElementById("review").before(resume);
    } else {
      message.textContent = "Review the access below.";
      document.getElementById("review").hidden = false;
      document.getElementById("client").textContent = details.clientName;
      document.getElementById("redirect").textContent = "Returns to: " + new URL(details.registeredRedirectUri).origin;
      document.getElementById("scopes").textContent = "Sign-in scopes: " + details.requestedOAuthScopes.join(", ");
      const approve = document.getElementById("approve"), deny = document.getElementById("deny");
      document.getElementById("confirm").onchange = (event) => { approve.disabled = !event.target.checked; };
      async function decide(action) {
        approve.disabled = true; deny.disabled = true;
        let body;
        if (action === "approve") {
          let operation = readStored(sessionStorage, OPERATION);
          if (!operation || operation.id !== id || operation.body.data.consentNonce !== details.consentNonce) {
            operation = { id, expiresAt: Date.parse(details.expiresAt), body: {
              mutationId: crypto.randomUUID(), workspaceId: details.workspaceId, entityId: crypto.randomUUID(),
              action: "create_connection", expectedRevision: 0, data: { provider: "chatgpt", clientId: details.clientId,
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
          else message.textContent = "The connection was already saved. Start a new ChatGPT connection request to complete sign-in.";
        } catch (error) { message.textContent = error.message; }
      }
      approve.onclick = () => decide("approve"); deny.onclick = () => decide("deny");
    }
  }
} catch (error) { clearSession(sessionStorage); message.textContent = error.message; }
