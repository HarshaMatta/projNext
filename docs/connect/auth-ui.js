import { clearSession, signInWithPassword, startSignIn } from "./client.js";

/** Wires primary Sign in with Apple and optional email/password reviewer sign-in without <form> navigation. */
export function createAuthControls({ authorizationId = null, messageEl, onSignedIn, onSignedOut }) {
  const signin = document.getElementById("signin");
  const signout = document.getElementById("signout");
  const panel = document.getElementById("reviewer-panel");
  const emailInput = document.getElementById("reviewer-email");
  const passwordInput = document.getElementById("reviewer-password");
  const submit = document.getElementById("reviewer-submit");

  let activeConfig = null;
  let bound = false;

  function hideSignIn() {
    if (signin) signin.hidden = true;
    if (panel) panel.hidden = true;
  }

  function showSignOut(visible) {
    if (signout) {
      signout.hidden = !visible;
      signout.disabled = false;
    }
  }

  function bindOnce() {
    if (bound) return;
    bound = true;

    if (signin) {
      signin.onclick = async () => {
        if (!activeConfig) return;
        signin.disabled = true;
        try {
          location.assign(await startSignIn(activeConfig, authorizationId, sessionStorage));
        } catch {
          messageEl.textContent = "Sign-in could not start. Reload this connection request.";
          signin.disabled = false;
        }
      };
    }

    const submitEmail = async () => {
      if (!activeConfig || !emailInput || !passwordInput || !submit) return;
      const email = emailInput.value;
      const password = passwordInput.value;
      passwordInput.value = "";
      submit.disabled = true;
      if (signin) signin.disabled = true;
      try {
        await signInWithPassword(activeConfig, email, password, sessionStorage);
        hideSignIn();
        showSignOut(true);
        await onSignedIn(activeConfig);
      } catch (error) {
        messageEl.textContent = error.message || "Email sign-in failed.";
        submit.disabled = false;
        if (signin) signin.disabled = false;
      }
    };

    if (submit) submit.onclick = submitEmail;
    if (passwordInput) {
      passwordInput.onkeydown = (event) => {
        if (event.key === "Enter") {
          event.preventDefault();
          submitEmail();
        }
      };
    }

    if (signout) {
      signout.onclick = () => {
        clearSession(sessionStorage);
        showSignOut(false);
        if (onSignedOut) onSignedOut(activeConfig);
      };
    }
  }

  return {
    enableSignIn(config) {
      activeConfig = config;
      bindOnce();
      showSignOut(false);
      if (signin) {
        signin.hidden = false;
        signin.disabled = false;
      }
      if (panel) {
        panel.hidden = false;
        if (new URLSearchParams(location.search).get("reviewer") === "1") panel.open = true;
      }
      if (submit) submit.disabled = false;
    },
    setSignedIn(config) {
      activeConfig = config;
      bindOnce();
      hideSignIn();
      showSignOut(true);
    },
  };
}
