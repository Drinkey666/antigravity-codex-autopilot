# Codex Autopilot project profile

Copy to CODEX_AUTOPILOT_PROFILE.md at the workspace root or to docs/brain/CODEX_AUTOPILOT_PROFILE.md. The latter takes precedence. Paths below are relative to the workspace unless marked otherwise.

## Defaults

| Setting | Project value |
| --- | --- |
| Model | Inherit CLI configuration. To override, set -Model to an installed model ID. |
| Service tier | Inherit CLI configuration, or choose default, priority, or flex when supported. |
| Reasoning effort | medium, with low for mechanical work and high for difficult investigation. |
| Approval mode | approve-for-me |
| Scratch | .tmp\codex-autopilot\<task-id> (keep ignored) |
| live_log | codex_live.log under the task scratch directory |

## Boundaries

- Writable paths for this example are src/, tests/, and the task scratch directory. List the exact allowed paths in each task prompt.
- Extra writable roots via -AddDirs default to none. If a turn authorizes an extra repository, record its absolute root and list allowed paths in that repository separately.
- Protect release/snapshots/ and any existing user changes outside the turn's scope.
- Disallow git reset --hard, git clean -fd, git push, and deployment commands in delegated work.
- Exclude tests/legacy/ from the standard test command. Identify an explicit task exception if legacy tests are required.

## Verification and receipt

Ask Codex to run the repository's scoped test command, replacing the example test filter with the task's actual filter. After exit, Antigravity runs one read-only check.

~~~powershell
git status --short --untracked-files=all
~~~

The final reply should include:

- Outcome and whether each acceptance criterion was met.
- Changed paths grouped by repository and purpose.
- Exact test commands and outcomes, including skipped tests and reasons.
- Confirmation that protected files and forbidden commands were respected.
- Cleanup performed and any outstanding errors or follow-up work.
