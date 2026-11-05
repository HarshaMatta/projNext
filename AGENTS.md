# Repository collaboration

For Next V2 storage/integration work, begin with `planning/next-v2/README.md` and `WORKING_AGREEMENT.md`. Historical root plans describe V1 and are not the current V2 delivery contract.

- Read live progress with `python3 tools/next_progress.py status` before implementation.
- Claim a dependency-ready task with a unique agent label, feature branch and next action. If credentials are unavailable, report the coordination blocker; do not invent a successful claim.
- Use independent worktrees/branches for concurrent contributors. Resource reservations are cooperative, not file locks.
- Record meaningful checkpoints, blockers and handoffs; heartbeat while active and release when stopping.
- Include per-task acceptance evidence and exact tested commits in PRs. A separate reviewer verifies integration before marking a task done.
- Never force-push or merge the coordination branch into main. Never store credentials or personal vault contents in logs or fixtures.
- Do not equate coordinator tests with native app verification. Record unavailable toolchains honestly.

These rules govern V2 implementation, not unrelated read-only investigation. Follow the user's current instructions if scope changes. This file does not authorize deployment or messaging other people.

## Agent orchestration

When asked to implement Next work, act as coordinator and follow [the orchestration policy](planning/next-v2/AGENT_ORCHESTRATION.md). This is standing authorization to delegate bounded subtasks to the roles in `.codex/agents/` when the runtime supports them. Select the configured models automatically; do not ask the user to choose models for ordinary assignments. Respect user scope and budget overrides.

Use at most three concurrent workers. Only the coordinator delegates; workers do not spawn more workers. Each implementation task has one claimant and an isolated worktree. Read-only advisers and reviewers do not acquire a second claim on that task. Follow the existing progress protocol, including dependency gates.

In clients that do not load custom agent files, read the role file and pass its instructions, model and reasoning setting explicitly to the supported spawn tool. If model selection/delegation is unavailable, report the limitation honestly; do not claim a model switch occurred.

## External Gemini lane

Harsha's Gemini contributor runs separately in Antigravity/Gemini CLI using Google sign-in. Read planning/next-v2/GEMINI_WORKER.md. Keep this lane supplied with bounded ready work, review its pending PRs and resolve blockers before assigning overlapping work elsewhere. The external worker counts toward the three-worker total; it uses a gemini- actor label and the same claims/evidence gates. Do not attempt to launch Gemini through an OpenAI model ID or claim a remote session is running without evidence.
