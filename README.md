[English](README.md) | [简体中文](README.zh-CN.md)

# Antigravity Codex Autopilot

[![Windows](https://img.shields.io/badge/OS-Windows-blue)](#prerequisites) ![PowerShell 5.1 and 7+](https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-blue) [![Antigravity Skill](https://img.shields.io/badge/Antigravity-Skill-purple)](SKILL.md) [![MIT License](https://img.shields.io/badge/license-MIT-green)](LICENSE)

An Antigravity skill and UTF-8 PowerShell runner for delegating Windows development tasks to local Codex CLI.

## Why this exists

Antigravity plans the work, sets the writable paths and retry limits, and verifies the result. Codex handles implementation, tests, and bulk edits. Keeping long command output in a live log saves conversation context. The runner handles Windows argument quoting and streams UTF-8 so Chinese and other Unicode text survives from prompt to reply.

## Architecture

~~~mermaid
flowchart LR
    A["Antigravity plans and scopes the task"] --> P["UTF-8 task prompt"]
    P --> R["PowerShell runner"]
    R --> C["Local Codex CLI"]
    C --> B["Live log, last reply, and session ID"]
    B --> V["Antigravity verifies and closes or resumes"]
    C -.-> D["Codex Desktop sidebar"]
~~~

## Features

- Automatic CLI discovery and support for native executables and batch shims.
- UTF-8 stdin, JSONL progress summaries, and a dry run that reports the exact Codex arguments.
- Fresh sessions, targeted resumes, optional Desktop visibility, and explicitly authorized multi-repository writes.
- Scoped installation, project profiles, and an offline test suite.

## Prerequisites

- Windows 10 or 11 with Windows PowerShell 5.1 or PowerShell 7+.
- Antigravity and a local Codex CLI available on `PATH` or bundled with Codex Desktop.
- Git and a CLI build that supports the selected options. Check `codex exec --help` for flags supported by your build. [Codex CLI reference](https://developers.openai.com/codex/cli/reference)

## Installation

### Option 1 — Clone directly into the global skill directory

~~~powershell
$repoUrl = 'https://github.com/Drinkey666/antigravity-codex-autopilot.git'
git clone $repoUrl "$env:USERPROFILE\.gemini\config\skills\codex-autopilot"
~~~

### Option 2 — Clone anywhere and run the installer

Set `$repoUrl` as shown above and choose either scope. Workspace scope installs to `.agents\skills\codex-autopilot` under the specified project.

~~~powershell
git clone $repoUrl
Set-Location .\antigravity-codex-autopilot

.\scripts\install.ps1 -Scope Global
.\scripts\install.ps1 -Scope Workspace -WorkspaceRoot 'D:\Work\example-project'
~~~

Use the same scope and root with `-Force` to refresh the three runtime files, or with `-Uninstall` to remove the installed skill directory. Manage a direct clone as a Git checkout.

## Configuration and environment variables

| Variable | Purpose |
| --- | --- |
| `CODEX_EXE` | Full path to Codex. `-CodexExe` takes precedence. |
| `CODEX_AUTOPILOT_MODEL` | Optional model override. `-Model` takes precedence. |
| `CODEX_AUTOPILOT_SERVICE_TIER` | Optional `default`, `priority`, or `flex`. `-ServiceTier` takes precedence. |
| `CODEX_AUTOPILOT_SCRATCH` | Directory for bridge files. Defaults to `$env:TEMP\codex-autopilot`. |

The CLI inherits model and service tier from `~/.codex/config.toml` when those overrides are empty. The runner defaults to `-Effort medium` and `-ApprovalMode approve-for-me`. Set `-Effort ''` to inherit the configured reasoning effort.

## Usage

In Antigravity, ask “Use codex-autopilot to implement this change and run the scoped tests. Write only inside this repository and report the verification results.”

For direct use, start at the project root. If installed for the workspace, point `$runner` to `.agents\skills\codex-autopilot\scripts\run_codex.ps1`.

~~~powershell
$workspace = (Get-Location).Path
$runner = Join-Path $env:USERPROFILE '.gemini\config\skills\codex-autopilot\scripts\run_codex.ps1'
$bridge = Join-Path (Join-Path $env:TEMP 'codex-autopilot') ([guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($bridge)
$prompt = Join-Path $bridge '_codex_prompt.txt'
$log = Join-Path $bridge 'codex_live.log'
$task = @{ Workdir = $workspace; PromptFile = $prompt; LiveLog = $log }
[IO.File]::WriteAllText($prompt, 'Implement the scoped change and run the listed tests.', (New-Object Text.UTF8Encoding($false)))

& $runner @task -DryRun
& $runner @task

# Optional alternative fresh run with an authorized second repository.
& $runner @task -AddDirs @('D:\Work\shared-library')

# Replace the prompt with the targeted follow-up text before resuming.
$id = Get-Content -LiteralPath (Join-Path $bridge '_codex_session_id.txt') -Encoding UTF8 -Raw
& $runner @task -ResumeId $id
~~~

Repeat any authorized `-AddDirs` when resuming a multi-repo task. Each run refreshes its bridge files. Give concurrent tasks distinct bridge paths.

Watch `codex_live.log` from a second PowerShell window with `Get-Content -LiteralPath $log -Tail 20 -Wait -Encoding UTF8` after assigning the same `$log` path there. Supported Codex Desktop builds can also show fresh runs in the sidebar. Use `-NoDesktopSidebar` to omit the fresh session source label.

## Project profiles

Copy the [example profile](examples/CODEX_AUTOPILOT_PROFILE.example.md) to `docs/brain/CODEX_AUTOPILOT_PROFILE.md` or `CODEX_AUTOPILOT_PROFILE.md` at the workspace root. Antigravity checks the `docs/brain` path first. Set project defaults, extra writable roots, scratch paths, protected files, excluded tests, and the verification receipt there.

## Testing

Run the offline suite from the checkout. It uses temporary local stubs and calls no API.

~~~powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\test_run_codex.ps1
~~~

## Safety boundaries

- Keep the sandbox enabled. The project and each `-AddDirs` entry grant directory-level access. Specify any narrower write whitelist in the task prompt.
- Require explicit turn authorization for destructive Git operations, deployment, or pushes. Keep credentials and sensitive paths out of prompts and logs.
- Start fresh per task, then resume for targeted follow-ups. Stop after three rounds, after two retries on the same issue, or immediately on quota, rate-limit, or fatal errors. Use 15-minute standard and 25-minute heavy round limits.

## FAQ and troubleshooting

- **PowerShell blocks the script.** Use an approved execution policy. When permitted, `-ExecutionPolicy Bypass` on the invocation applies only to that PowerShell process.
- **Antigravity cannot find the skill.** Open a new conversation in the project after installing so the skill can be discovered.
- **The Desktop thread is missing.** Tail the live log. If the thread appears, treat the sidebar as read-only and submit follow-ups through the runner.
- **Windows finds both an executable and a shim.** Discovery prefers `codex.exe` on `PATH` before `codex.cmd` or `codex.bat`. A batch shim runs through `cmd.exe`. Use `-CodexExe` to select a specific file.

## License

[MIT](LICENSE)
