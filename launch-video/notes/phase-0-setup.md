# Phase 0: Setup report

Checked 2026-09-29. No software was installed.

## Environment

- Xcode: 27.0 (build 27A266a).
- Active developer directory: `/Applications/Xcode.app/Contents/Developer`.
- Command Line Tools package: 26.6.0.0.1781586589.
- Swift: Apple Swift 6.4 (swiftlang-6.4.0.34.1).
- Node.js: v25.8.1; meets the Node 20+ requirement.
- npm: 11.11.0.
- ffmpeg and ffprobe: not installed / not on PATH.
- Python: 3.14.5; NumPy and SciPy are not installed.
- Remotion scaffold check: `npx create-video` / npm registry metadata lookup did not return before the network request stalled. No package was installed and scaffoldability could not be verified in this environment. Retry when npm registry access is available; use the free/default options and do not enable paid services.

## macOS permissions for Phase 3

Grant permissions to the process that actually runs `launch-video/driver`:

1. If launched from Terminal, grant them to the terminal app in use (for example, Terminal or iTerm). If launched from Codex's integrated terminal, grant them to Codex. If launched from both, grant access to both apps.
2. Open **System Settings → Privacy & Security → Accessibility**. Enable the relevant app. If it is not listed, use **+**, select the app from Applications, and enable it.
3. Open **System Settings → Privacy & Security → Screen & System Audio Recording** (called **Screen Recording** on some macOS versions). Enable the same app. If it is not listed, use **+** to add it.
4. Quit and reopen the app whose permission changed. macOS may show a first-use prompt; choose **Open System Settings** and enable the app there.
5. Confirm with a small driver permission check before recording. Accessibility is needed to inspect/control UI and send input; Screen Recording is needed to capture the app window.

Permission status is not readable/verified by this command-line check. The Phase 0 gate remains open until the user grants both permissions to the intended runner.
