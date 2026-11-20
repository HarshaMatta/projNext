import { loadConfig, exchangeCallback, clearSession } from "../connect/client.js";
const params = new URLSearchParams(location.search), codes = params.getAll("code");
history.replaceState(null, "", location.pathname); // Remove codes/errors before network calls or user-facing errors.
try {
  if (codes.length !== 1 || params.has("error")) throw new Error("Sign-in was cancelled or expired. Start a new connection.");
  const config = await loadConfig();
  const id = await exchangeCallback(config, codes[0], sessionStorage);
  location.replace(config.appBaseUrl + (id === null
    ? "connect/manage.html"
    : "connect/consent.html?authorization_id=" + encodeURIComponent(id)));
} catch (error) {
  clearSession(sessionStorage);
  document.getElementById("message").textContent = error.message;
}
