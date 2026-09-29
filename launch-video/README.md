# Next Launch Video Pipeline ($0 AI-Automated)

This directory contains the complete automated pipeline to produce the official **40-second master launch video** (plus 9:16 and 1:1 cuts) for Next using free tools and Claude Code / Codex.

---

## Quick Start for Collaborators

### 1. Prerequisites (macOS)
```bash
brew install ffmpeg node
pip3 install numpy scipy
```
*Requires Node 20+ and Xcode Command Line Tools (`xcode-select --install`).*

### 2. macOS Permissions (Crucial)
Open **System Settings → Privacy & Security** and ensure your Terminal / IDE running Claude Code has:
1. **Accessibility** (Enabled)
2. **Screen & System Audio Recording** (Enabled)

*(Restart your terminal app if you just granted permissions).*

### 3. Demo Workspace Vault
The clean demo Markdown vault is included in this repository at:
* Direct directory: [`dev-vault-fixtures/app-store-demo/`](../dev-vault-fixtures/app-store-demo/)
* Zipped bundle: [`launch-video/demo-workspace.zip`](./demo-workspace.zip)

---

## Running with Claude Code

Start Claude Code in the project root:
```bash
claude
```

### Step 1: Pre-Flight Check (Inspect first, no edits)
To inspect the environment, check permissions, verify the macOS build, and see where the project currently stands:
👉 Copy the prompt from [`INITIAL_CHECK_PROMPT.txt`](./INITIAL_CHECK_PROMPT.txt)  
*(or run `cat launch-video/INITIAL_CHECK_PROMPT.txt | pbcopy`)*

### Step 2: Full Autonomous Execution (One-Shot)
Once pre-flight passes, trigger the autonomous build, recording, and Remotion rendering pipeline:
👉 Copy the prompt from [`ONE_SHOT_PROMPT.txt`](./ONE_SHOT_PROMPT.txt)  
*(or run `cat launch-video/ONE_SHOT_PROMPT.txt | pbcopy`)*

---

## Directory Structure

* [`PLAN.md`](./PLAN.md) — The master specification: goals, constraints, storyboard, contracts, and phased execution steps.
* [`AGENTS.md`](./AGENTS.md) — Agent operating rules and constraints.
* [`INITIAL_CHECK_PROMPT.txt`](./INITIAL_CHECK_PROMPT.txt) — Read-only environment, permission, and build sanity check.
* [`ONE_SHOT_PROMPT.txt`](./ONE_SHOT_PROMPT.txt) — Full autonomous execution prompt.
* [`copy.json`](./copy.json) — On-screen overlay copy, timing, and end-card text.
* [`driver/`](./driver/) — Swift automation package driving the real app via accessibility APIs and capturing via ScreenCaptureKit.
* [`scenes/`](./scenes/) — JSON driver scripts for each shot (01_quick_capture, 02_drag_to_schedule, 03_ai_plan, 04_markdown_reveal).
* [`remotion/`](./remotion/) — React/Remotion video project handling virtual camera zooms, spring physics, speed ramps, and text overlays.
* [`sfx/`](./sfx/) — Python script and synthesized sound effect WAVs.
* [`music/`](./music/) — Background soundtrack and license confirmation.
* [`notes/`](./notes/) — Phase-by-phase verification reports and screenshots.
* [`out/`](./out/) — Rendered final video cuts (`master_mixed.mp4`, `master_9_16.mp4`, `master_1_1.mp4`).
