# Review, Xcode, and the cross-repo board

Agents should link the Actions attempt and tested checkout SHA from its job summary in the PR and task evidence. A PR head and the integration commit tested by Actions can differ. Follow the run link for the final outcome. Repeat relevant checks after changes.

## Xcode

Dispatch **Next V2 native checks (manual)** on the trusted feature branch to test its current commit. The runner requires the labels in the workflow and Xcode 27.1 build 27A9275. Check the summary SHA against your intended revision. Download and unzip the native artifact, then open a test result directory ending in .xcresult in Xcode. The report and logs also cover failures. The default runs the macOS suite, NextCore tests and an iOS Simulator compile. A queued job still needs an available matching Mac. Run this manually only for reviewed code on the self-hosted runner.

## Enable a personal GitHub Project

Choose a private personal project, or create one with `gh project create --owner HarshaMatta --title 'Engineering work'`. Use its number from the project URL. Keep the default Status options Todo, In Progress and Done. Add a board view grouped by Status. Add issues and PRs from other repositories to the same project as desired.

In the repo's Actions settings, set variable `NEXT_PROJECT_NUMBER` to the project number. Owner defaults to the repository owner. For another owner, set `NEXT_PROJECT_OWNER`. Set secret `NEXT_PROJECT_TOKEN` to a credential with write access to the destination project and read access to this private repository's contents and PRs. For a personal classic PAT use project and repo scopes; prefer the narrowest supported credential for the account. The repository GITHUB_TOKEN alone does not grant user Project writes.

After merging, dispatch **Sync Next task board** from main. Scheduled refreshes run twice per hour. Each task gets one draft card keyed by repo and task ID. The card contains its exact tracker status, owner, blocker, next action, dependencies, PR states and evidence. The Status column groups these into three broad stages. A merged PR leaves its task awaiting review until the tracker records acceptance. Direct edits to managed fields are overwritten on the next sync. Other repositories' cards are left alone. To disable sync, unset NEXT_PROJECT_NUMBER.

Local one-shot sync: `python3 tools/project_board.py --owner HarshaMatta --number NUMBER` with authenticated gh CLI. Use the same project number in CI. For other repositories, copy the PR template and composite evidence action into their real test jobs and use the same Project for shared review.
