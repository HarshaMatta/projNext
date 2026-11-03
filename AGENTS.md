# Repository collaboration

For Next V2 storage/integration work, begin with `planning/next-v2/README.md` and `WORKING_AGREEMENT.md`. Historical root plans describe V1 and are not the current V2 delivery contract.

- Read live progress with `python3 tools/next_progress.py status` before implementation.
- Claim a dependency-ready task with a unique agent label, feature branch and next action. If credentials are unavailable, report the coordination blocker; do not invent a successful claim.
- Use independent worktrees/branches for concurrent contributors. Resource reservations are cooperative, not file locks.
- Record meaningful checkpoints, blockers and handoffs; heartbeat while active and release when stopping.
- Include per-task acceptance evidence and exact tested commits in PRs. A separate reviewer verifies integration before marking a task done.
- Never force-push or merge the coordination branch into main. Never store credentials or personal vault contents in logs or fixtures.
- Do not equate coordinator tests with native app verification. Record unavailable toolchains honestly.

These rules govern V2 implementation, not unrelated read-only investigation. Follow the user's current instructions if scope changes. This file does not authorize deployment, messaging other people, or spawning additional agents.
