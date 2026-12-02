[English](README.md) | [简体中文](README.zh-CN.md)

# Antigravity Codex Autopilot

[![Windows](https://img.shields.io/badge/OS-Windows-blue)](#前置条件) ![PowerShell 5.1 and 7+](https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-blue) [![Antigravity Skill](https://img.shields.io/badge/Antigravity-Skill-purple)](SKILL.md) [![MIT License](https://img.shields.io/badge/license-MIT-green)](LICENSE)

通过 Antigravity 技能和支持 UTF-8 的 PowerShell 运行器，将 Windows 开发任务委托给本地 Codex CLI。

## 为什么需要它

Antigravity 负责规划、限定可写路径和重试次数，并验证结果。Codex 负责实现、测试和批量编辑。将长命令输出保存在实时日志中，可以节省对话上下文。运行器处理 Windows 参数引号和 UTF-8 数据流，让中文及其他 Unicode 文本在提示词和回复中保持完整。

## 架构

~~~mermaid
flowchart LR
    A["Antigravity 规划任务并限定范围"] --> P["UTF-8 任务提示词"]
    P --> R["PowerShell 运行器"]
    R --> C["本地 Codex CLI"]
    C --> B["实时日志、最终回复和会话 ID"]
    B --> V["Antigravity 验证并收尾或续接"]
    C -.-> D["Codex Desktop 侧边栏"]
~~~

## 功能

- 自动查找 CLI，支持原生可执行文件和批处理启动脚本。
- 通过 UTF-8 标准输入传递提示词，汇总 JSONL 进度，并通过试运行查看完整的 Codex 参数。
- 支持新建会话、定向续接、可选的 Desktop 侧边栏显示，以及经明确授权的跨仓库写入。
- 支持按范围安装、项目配置和离线测试。

## 前置条件

- Windows 10 或 11，以及 Windows PowerShell 5.1 或 PowerShell 7+。
- Antigravity，以及可通过 `PATH` 找到或随 Codex Desktop 附带的本地 Codex CLI。
- Git，以及支持所选选项的 CLI 版本。通过 `codex exec --help` 查看当前版本支持的参数。[Codex CLI 参考](https://developers.openai.com/codex/cli/reference)

## 安装

### 方式一 — 直接克隆到全局技能目录

~~~powershell
$repoUrl = 'https://github.com/Drinkey666/antigravity-codex-autopilot.git'
git clone $repoUrl "$env:USERPROFILE\.gemini\config\skills\codex-autopilot"
~~~

### 方式二 — 克隆到任意位置后运行安装脚本

按上例设置 `$repoUrl`，再选择一种安装范围。工作区安装会将技能放入指定项目下的 `.agents\skills\codex-autopilot`。

~~~powershell
git clone $repoUrl
Set-Location .\antigravity-codex-autopilot

.\scripts\install.ps1 -Scope Global
.\scripts\install.ps1 -Scope Workspace -WorkspaceRoot 'D:\Work\example-project'
~~~

使用相同的安装范围和根目录，加上 `-Force` 可刷新三个运行时文件，加上 `-Uninstall` 可移除已安装的技能目录。直接克隆的目录按普通 Git 工作副本管理。

## 配置和环境变量

| 变量 | 用途 |
| --- | --- |
| `CODEX_EXE` | Codex 的完整路径，`-CodexExe` 优先。 |
| `CODEX_AUTOPILOT_MODEL` | 可选的模型覆盖值，`-Model` 优先。 |
| `CODEX_AUTOPILOT_SERVICE_TIER` | 可选值为 `default`、`priority` 或 `flex`，`-ServiceTier` 优先。 |
| `CODEX_AUTOPILOT_SCRATCH` | 桥接文件目录，默认为 `$env:TEMP\codex-autopilot`。 |

没有模型和服务层级覆盖值时，CLI 沿用 `~/.codex/config.toml`。运行器默认使用 `-Effort medium` 和 `-ApprovalMode approve-for-me`。传入 `-Effort ''` 可沿用已配置的推理强度。

## 使用方法

在 Antigravity 中可以直接说：“用 codex-autopilot 实现这项改动并运行范围内的测试。只写入当前仓库，并汇报验证结果。”

直接调用时，从项目根目录开始。如果采用工作区安装，将 `$runner` 指向 `.agents\skills\codex-autopilot\scripts\run_codex.ps1`。

~~~powershell
$workspace = (Get-Location).Path
$runner = Join-Path $env:USERPROFILE '.gemini\config\skills\codex-autopilot\scripts\run_codex.ps1'
$bridge = Join-Path (Join-Path $env:TEMP 'codex-autopilot') ([guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($bridge)
$prompt = Join-Path $bridge '_codex_prompt.txt'
$log = Join-Path $bridge 'codex_live.log'
$task = @{ Workdir = $workspace; PromptFile = $prompt; LiveLog = $log }
[IO.File]::WriteAllText($prompt, '实现范围内的改动，并运行指定测试。', (New-Object Text.UTF8Encoding($false)))

& $runner @task -DryRun
& $runner @task

# 可选的新会话示例，包含已授权的第二个仓库。
& $runner @task -AddDirs @('D:\Work\shared-library')

# 续接前，将提示词替换为本轮需要解决的具体问题。
$id = Get-Content -LiteralPath (Join-Path $bridge '_codex_session_id.txt') -Encoding UTF8 -Raw
& $runner @task -ResumeId $id
~~~

续接跨仓库任务时，继续传入已授权的 `-AddDirs`。每次运行都会刷新桥接文件。并发任务应使用各自独立的桥接路径。

在另一个 PowerShell 窗口将 `$log` 设为同一日志路径，再运行 `Get-Content -LiteralPath $log -Tail 20 -Wait -Encoding UTF8` 查看实时进度。支持此功能的 Codex Desktop 版本也可在侧边栏显示新会话。使用 `-NoDesktopSidebar` 可省略新会话的来源标签。

## 项目配置

将[示例配置](examples/CODEX_AUTOPILOT_PROFILE.example.md)复制到工作区中的 `docs/brain/CODEX_AUTOPILOT_PROFILE.md` 或根目录下的 `CODEX_AUTOPILOT_PROFILE.md`。Antigravity 优先检查 `docs/brain` 路径。在配置中指定项目默认值、额外可写根目录、临时路径、受保护文件、排除的测试和验证回执要求。

## 测试

在仓库目录中运行离线测试。测试仅使用临时的本地模拟程序，不调用 API。

~~~powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\test_run_codex.ps1
~~~

## 安全边界

- 保持沙箱启用。项目目录和每个 `-AddDirs` 条目提供目录级访问权限。需要更窄的可写白名单时，在任务提示词中明确列出。
- 破坏性 Git 操作、部署或推送须获得本轮明确授权。避免在提示词和日志中包含凭据或敏感路径。
- 每项任务先新建会话，再为具体问题续接。最多运行三轮，同一问题最多重试两次。遇到配额耗尽、速率限制或致命错误时立刻停止。普通轮次限时 15 分钟，复杂轮次限时 25 分钟。

## 常见问题与排查

- **PowerShell 阻止运行脚本。** 使用获准的执行策略。在允许的情况下，为单次调用指定 `-ExecutionPolicy Bypass`，仅影响该 PowerShell 进程。
- **Antigravity 找不到技能。** 安装后在项目中开启新对话，以便发现技能。
- **Desktop 未显示会话。** 查看实时日志。若侧边栏显示了会话，请将其用于查看进度，通过运行器提交后续提示词。
- **Windows 同时找到了可执行文件和启动脚本。** 在 `PATH` 上优先查找 `codex.exe`，其次查找 `codex.cmd` 或 `codex.bat`。批处理启动脚本由 `cmd.exe` 执行。可通过 `-CodexExe` 指定文件。

## 许可证

[MIT](LICENSE)
