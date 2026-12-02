---
name: codex-autopilot
description: Plan and verify Windows coding tasks in Antigravity while delegating implementation, tests, bulk edits, and verification to local Codex CLI.
---

# Codex Autopilot

## Project override check

Read the first existing profile in this order before delegating.

1. <workspace>/docs/brain/CODEX_AUTOPILOT_PROFILE.md
2. <workspace>/CODEX_AUTOPILOT_PROFILE.md

Use the profile for project defaults, writable paths, protected files, commands, and the verification receipt. Keep the current turn's authorization and the safety rules below in force. Without a profile, use the defaults here and derive the narrowest whitelist from the task.

## Global defaults

| Setting | Default |
| --- | --- |
| Runner | Windows PowerShell 5.1 or PowerShell 7+. Find Codex via -CodexExe, CODEX_EXE, PATH, then the Codex Desktop embedded binary. |
| Approval | --approve-for-me. Use --full-auto only when appropriate for the task and supported by the installed CLI. Always keep sandboxing enabled. |
| Model and service tier | Inherit ~/.codex/config.toml. Override via -Model / CODEX_AUTOPILOT_MODEL or -ServiceTier / CODEX_AUTOPILOT_SERVICE_TIER. Flags take precedence. |
| Reasoning effort | Choose low for mechanical edits, medium for ordinary feature work, or high for difficult investigation. Cap at high. |
| Sessions | Start with a fresh_short session for each task. Resume the recorded session for a targeted follow-up on that task. |
| Progress | Use --thread-source vscode for fresh sessions so supported Codex Desktop versions can show them in the sidebar. Follow the live log when sidebar visibility is unavailable. |
| Limits | Up to three Codex rounds per task and two retries on the same issue. Allow 15 minutes per standard round or 25 minutes per heavy round. |

## Brain and Codex responsibilities

1. Antigravity plans the change and handles small, local edits directly. Delegate work that benefits from sustained implementation, testing, or review.
2. Pack each round into a single UTF-8 prompt. Include the goal, working directory, allowed write paths, explicit read/write exclusions, protected files, approval limits, test commands, cleanup requirements, and acceptance criteria. Ask for a receipt covering changed paths, checks and outcomes, unresolved issues, and any deviations.
3. Start the runner asynchronously and save the session ID after exit. Read the final reply and relevant log entries. Run one read-only verification command after exit, such as a project-specific status and diff summary. Any delegated test commands belong in the prompt.
4. Close out when the evidence meets the acceptance criteria. If a specific fix remains within scope and the round and retry limits permit, send a targeted follow-up using -ResumeId. Report the remaining blocker if the limits are exhausted.

## Safety boundaries

- Treat the worktree and each -AddDirs entry as sandbox roots. The prompt's narrower write whitelist is an additional instruction. Grant extra roots only with turn authorization.
- Preserve frozen artifacts and keep unrelated changes intact. Require explicit turn authorization for destructive Git operations, deployment, or pushes.
- Keep secrets and personal paths out of prompts, logs, receipts, and tracked files. Stop immediately on quota, rate-limit, or fatal errors.
- Treat the Codex Desktop sidebar as read-only while the runner owns the session. Submit follow-ups through the runner.

## Windows runner

Put the prompt and bridge files in a profile-approved ignored directory or under $env:TEMP\codex-autopilot. Set CODEX_AUTOPILOT_SCRATCH or pass -LiveLog to choose another directory. Use distinct bridge paths for each concurrent task. If omitted, reply and session ID files are placed next to the live log.

~~~powershell
$workspace = (Get-Location).Path
$bridge = Join-Path (Join-Path $env:TEMP 'codex-autopilot') ([guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $bridge | Out-Null
$prompt = Join-Path $bridge '_codex_prompt.txt'
$log = Join-Path $bridge 'codex_live.log'
# Write the packed task prompt to $prompt as UTF-8 before running.

$runner = Join-Path $env:USERPROFILE '.gemini\config\skills\codex-autopilot\scripts\run_codex.ps1'
# For a workspace installation, use this runner instead.
# $runner = Join-Path $workspace '.agents\skills\codex-autopilot\scripts\run_codex.ps1'

# Check path resolution and exact Codex arguments.
& $runner -Workdir $workspace -PromptFile $prompt -LiveLog $log -DryRun

# Fresh short session.
& $runner -Workdir $workspace -PromptFile $prompt -LiveLog $log

# Fresh short session with a separately authorized repository.
& $runner -Workdir $workspace -PromptFile $prompt -LiveLog $log -AddDirs @('D:\Work\shared-library')

# Round two or three. Write the follow-up prompt before running.
$id = Get-Content -LiteralPath (Join-Path $bridge '_codex_session_id.txt') -Raw -Encoding UTF8
& $runner -Workdir $workspace -PromptFile $prompt -LiveLog $log -ResumeId $id
~~~

Pass the same authorized -AddDirs when resuming a multi-repo task. Reuse bridge paths for sequential rounds only. Capture the session ID and any receipts you need before starting another round because the runner refreshes these files.

For Antigravity async execution, set WaitMsBeforeAsync to 5000 and NotificationTimeoutSeconds to 900 for a standard round or 1500 for a heavy round. React to the completion notification and avoid polling. If a round exceeds its deadline, stop it through the execution tool and confirm it has ended before retrying or closing out. A notification timeout alone may leave the process running.
