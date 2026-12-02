[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Workdir,
    [Parameter(Mandatory = $true)][string]$PromptFile,
    [ValidateSet('', 'low', 'medium', 'high')][string]$Effort = 'medium',
    [string]$Model = '',
    [ValidateSet('', 'priority', 'default', 'flex')][string]$ServiceTier = '',
    [ValidateSet('approve-for-me', 'full-auto')][string]$ApprovalMode = 'approve-for-me',
    [string]$CodexExe = '',
    [string[]]$AddDirs = @(),
    [string]$ResumeId = '',
    [string]$LiveLog = '',
    [string]$LastReplyFile = '',
    [string]$SessionIdFile = '',
    [switch]$NoDesktopSidebar,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

function Get-FullFileSystemPath {
    param([string]$Path)
    $provider = $null
    $drive = $null
    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
        $Path, [ref]$provider, [ref]$drive
    )
    if ($provider.Name -ne 'FileSystem' -or $resolved -match '[\x00-\x1f"<>|*?]') {
        throw "Expected a literal Windows filesystem path: $Path"
    }
    [IO.Path]::GetFullPath($resolved)
}

function Resolve-CodexExecutable {
    param([string]$ExplicitPath)

    foreach ($candidate in @(
        @{ Name = '-CodexExe'; Path = $ExplicitPath }
        @{ Name = 'CODEX_EXE'; Path = $env:CODEX_EXE }
    )) {
        if ($candidate.Path) {
            if (-not (Test-Path -LiteralPath $candidate.Path -PathType Leaf)) {
                throw "$($candidate.Name) must point to an existing executable file: $($candidate.Path)"
            }
            return Get-FullFileSystemPath $candidate.Path
        }
    }

    foreach ($name in @('codex.exe', 'codex.cmd', 'codex.bat', 'codex')) {
        foreach ($command in @(Get-Command -Name $name -CommandType Application -All -ErrorAction SilentlyContinue)) {
            if ($command.Source -and (Test-Path -LiteralPath $command.Source -PathType Leaf)) {
                return $command.Source
            }
        }
    }

    $desktopPath = '%USERPROFILE%\.codex\plugins\.plugin-appserver\codex.exe'
    if ($env:USERPROFILE) {
        $desktopPath = Join-Path $env:USERPROFILE '.codex\plugins\.plugin-appserver\codex.exe'
        if (Test-Path -LiteralPath $desktopPath -PathType Leaf) {
            return $desktopPath
        }
    }
    throw "Codex executable missing. Checked -CodexExe, CODEX_EXE, PATH (codex.exe, codex.cmd, codex.bat, codex), and $desktopPath. Set -CodexExe or CODEX_EXE to the full path of your Codex CLI."
}

function Quote-WinArg {
    param([AllowEmptyString()][string]$Value, [switch]$AlwaysQuote)

    if (-not $AlwaysQuote -and $Value -ne '' -and $Value -notmatch '[\s"]') {
        return $Value
    }

    # Double runs of backslashes before embedded quotes and before the closing quote.
    $escaped = $Value -replace '(\\*)"', '$1$1\"'
    $escaped = $escaped -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function Limit-OneLine {
    param([string]$Value, [int]$Limit)
    $Value = $Value -replace '[\r\n]+', ' '
    if ($Value.Length -le $Limit) {
        return $Value
    }
    $length = $Limit
    if ([char]::IsHighSurrogate($Value[$length - 1])) {
        $length--
    }
    return $Value.Substring(0, $length)
}

function Write-ProgressLine {
    param([string]$Message)
    $logWriter.WriteLine(('[{0:HH:mm:ss}] {1}' -f [DateTime]::Now, $Message))
}

if (-not (Test-Path -LiteralPath $Workdir -PathType Container)) {
    throw "Workdir must be an existing directory: $Workdir"
}
if (-not (Test-Path -LiteralPath $PromptFile -PathType Leaf)) {
    throw "PromptFile must be an existing UTF-8 file: $PromptFile"
}
$Workdir = Get-FullFileSystemPath $Workdir
$PromptFile = Get-FullFileSystemPath $PromptFile
$executable = Resolve-CodexExecutable $CodexExe

if (-not $Model) { $Model = $env:CODEX_AUTOPILOT_MODEL }
if (-not $ServiceTier -and $env:CODEX_AUTOPILOT_SERVICE_TIER) {
    $tierFromEnvironment = $env:CODEX_AUTOPILOT_SERVICE_TIER
    if ($tierFromEnvironment -notin @('priority', 'default', 'flex')) {
        throw 'CODEX_AUTOPILOT_SERVICE_TIER must be priority, default, or flex.'
    }
    $ServiceTier = $tierFromEnvironment
}
if ($Model -and $Model -notmatch '\A[A-Za-z0-9][A-Za-z0-9._:/-]*\z') {
    throw 'Model must be a model identifier beginning with a letter or digit.'
}
if ($null -ne $ResumeId) { $ResumeId = $ResumeId.Trim() }
$fresh = [string]::IsNullOrWhiteSpace($ResumeId)
if (-not $fresh -and $ResumeId -notmatch '\A[A-Za-z0-9][A-Za-z0-9._-]*\z') {
    throw 'ResumeId must be an identifier beginning with a letter or digit.'
}

if (-not $LiveLog) {
    $scratch = $env:CODEX_AUTOPILOT_SCRATCH
    if (-not $scratch) { $scratch = Join-Path $env:TEMP 'codex-autopilot' }
    $LiveLog = Join-Path $scratch 'codex_live.log'
}
$LiveLog = Get-FullFileSystemPath $LiveLog
$logParent = Split-Path -Parent $LiveLog
if (-not $LastReplyFile) { $LastReplyFile = Join-Path $logParent '_codex_last.txt' }
if (-not $SessionIdFile) { $SessionIdFile = Join-Path $logParent '_codex_session_id.txt' }
$LastReplyFile = Get-FullFileSystemPath $LastReplyFile
$SessionIdFile = Get-FullFileSystemPath $SessionIdFile
$bridgeFiles = @($LiveLog, $LastReplyFile, $SessionIdFile)
if (@($bridgeFiles | Sort-Object -Unique).Count -ne 3 -or $PromptFile -in $bridgeFiles) {
    throw 'Use distinct paths for the prompt, live log, last reply, and session ID.'
}

$arguments = @('exec', '-C', $Workdir)
foreach ($directory in $AddDirs) {
    if ([string]::IsNullOrWhiteSpace($directory)) { continue }
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
        throw "AddDirs entries must be existing directories: $directory"
    }
    $arguments += @('--add-dir', (Get-FullFileSystemPath $directory))
}
$arguments += "--$($ApprovalMode.ToLowerInvariant())"
if ($fresh -and -not $NoDesktopSidebar) { $arguments += @('--thread-source', 'vscode') }
if ($Model) { $arguments += @('-m', $Model) }
if ($ServiceTier) { $arguments += @('-c', ('service_tier="{0}"' -f $ServiceTier.ToLowerInvariant())) }
if ($Effort) { $arguments += @('-c', ('model_reasoning_effort="{0}"' -f $Effort.ToLowerInvariant())) }
if (-not $fresh) { $arguments += @('resume', $ResumeId) }
$arguments += @('--json', '-o', $LastReplyFile, '-')
$argumentLine = ($arguments | ForEach-Object { Quote-WinArg $_ }) -join ' '

# Read strict UTF-8 and strip an optional UTF-8 BOM from the prompt.
$utf8 = New-Object Text.UTF8Encoding($false, $true)
$prompt = $utf8.GetString([IO.File]::ReadAllBytes($PromptFile))
if ($prompt.StartsWith([string][char]0xFEFF, [StringComparison]::Ordinal)) {
    $prompt = $prompt.Substring(1)
}
$promptBytes = $utf8.GetBytes($prompt)

$startInfo = New-Object Diagnostics.ProcessStartInfo
$startInfo.FileName = $executable
$startInfo.Arguments = $argumentLine
$startInfo.WorkingDirectory = $Workdir
$startInfo.UseShellExecute = $false
$startInfo.CreateNoWindow = $true
$startInfo.RedirectStandardInput = $true
$startInfo.RedirectStandardOutput = $true
$startInfo.RedirectStandardError = $true
$startInfo.StandardOutputEncoding = $utf8
$startInfo.StandardErrorEncoding = $utf8
if ($startInfo.PSObject.Properties['StandardInputEncoding']) {
    $startInfo.StandardInputEncoding = $utf8
}

if ([IO.Path]::GetExtension($executable) -in @('.cmd', '.bat')) {
    # Expand these variables once inside cmd. Keep delayed expansion off so
    # literal percent signs and exclamation marks survive normal batch shims.
    $startInfo.FileName = Join-Path ([Environment]::SystemDirectory) 'cmd.exe'
    $startInfo.EnvironmentVariables['CODEX_AUTOPILOT_BATCH'] = $executable
    $argumentLine = ($arguments | ForEach-Object { Quote-WinArg $_ -AlwaysQuote }) -join ' '
    if ($executable.Length + $argumentLine.Length + 32 -gt 8191) {
        throw 'The batch command exceeds the cmd.exe length limit. Use -CodexExe with a native executable.'
    }
    $startInfo.EnvironmentVariables['CODEX_AUTOPILOT_BATCH_ARGS'] = $argumentLine
    $startInfo.Arguments = '/d /v:off /s /c ""%CODEX_AUTOPILOT_BATCH%" %CODEX_AUTOPILOT_BATCH_ARGS%"'
}

if ($DryRun) {
    'DRY_RUN=true'
    "CODEX_EXE=$executable"
    "CODEX_ARGS=$argumentLine"
    "CODEX_LIVE_LOG=$LiveLog"
    "CODEX_LAST_REPLY=$LastReplyFile"
    "CODEX_SESSION_ID_FILE=$SessionIdFile"
    "CODEX_PROMPT_BYTES=$($promptBytes.Length)"
    exit 0
}

$threadId = if ($fresh) { '' } else { $ResumeId }
$exitCode = 1
$stderr = ''
$proc = New-Object Diagnostics.Process
$proc.StartInfo = $startInfo
$logWriter = $null
$logStream = $null
$started = $false
$previousInputEncoding = [Console]::InputEncoding
$previousOutputEncoding = [Console]::OutputEncoding
$OutputEncoding = $utf8

try {
    [Console]::InputEncoding = $utf8
    [Console]::OutputEncoding = $utf8
    foreach ($path in $bridgeFiles) {
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
    }

    # Readers can tail this file. Another writer using the same log fails
    # before it can clear the current run's reply or session ID.
    $logStream = [IO.File]::Open($LiveLog, 'Create', 'Write', 'Read')
    $logWriter = New-Object IO.StreamWriter($logStream, $utf8)
    $logWriter.AutoFlush = $true
    $staleFiles = @($LastReplyFile)
    if ($fresh) { $staleFiles += $SessionIdFile }
    foreach ($path in $staleFiles) {
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            Remove-Item -LiteralPath $path
        }
    }

    $started = $proc.Start()
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    $stdin = $proc.StandardInput
    $inputTask = $stdin.BaseStream.WriteAsync($promptBytes, 0, $promptBytes.Length)
    $inputError = $null
    $lineTask = $proc.StandardOutput.ReadLineAsync()
    while ($true) {
        if ($inputTask) {
            [void][Threading.Tasks.Task]::WaitAny([Threading.Tasks.Task[]]@($inputTask, $lineTask))
            if ($inputTask.IsCompleted) {
                try {
                    [void]$inputTask.GetAwaiter().GetResult()
                } catch {
                    $inputError = $_
                } finally {
                    $stdin.Close()
                    $inputTask = $null
                }
            }
            if (-not $lineTask.IsCompleted) { continue }
        }
        $line = $lineTask.GetAwaiter().GetResult()
        if ($null -eq $line) { break }
        $lineTask = $proc.StandardOutput.ReadLineAsync()

        try {
            $event = ConvertFrom-Json -InputObject $line -ErrorAction Stop
        } catch {
            Write-ProgressLine "RAW $line"
            continue
        }
        switch ($event.type) {
            'thread.started' {
                $threadId = [string]$event.thread_id
                [IO.File]::WriteAllText($SessionIdFile, $threadId, $utf8)
                Write-ProgressLine "thread.started id=$threadId"
            }
            { $_ -in @('item.started', 'item.completed') } {
                $item = $event.item
                switch ($item.type) {
                    'command_execution' {
                        $command = Limit-OneLine $item.command 120
                        $status = ''
                        if ($null -ne $item.exit_code) { $status = " exit_code=$($item.exit_code)" }
                        Write-ProgressLine "$($event.type) command_execution $command$status"
                    }
                    'file_change' {
                        $paths = $item.changes | ForEach-Object { $_.path }
                        Write-ProgressLine "$($event.type) file_change $($paths -join ', ')"
                    }
                    'agent_message' {
                        Write-ProgressLine "$($event.type) agent_message $(Limit-OneLine $item.text 140)"
                    }
                }
            }
            'turn.completed' {
                $counts = foreach ($field in @('input_tokens', 'cached_input_tokens', 'output_tokens', 'reasoning_output_tokens', 'total_tokens')) {
                    if ($event.usage -and $null -ne $event.usage.$field) {
                        "$field=$($event.usage.$field)"
                    }
                }
                Write-ProgressLine ("turn.completed " + ($counts -join ' ')).TrimEnd()
            }
            { $_ -in @('error', 'turn.failed') } { Write-ProgressLine $line }
            default {
                if (-not $event.type) { Write-ProgressLine "RAW $line" }
            }
        }
    }

    if ($inputTask) {
        try {
            [void]$inputTask.GetAwaiter().GetResult()
        } catch {
            $inputError = $_
        } finally {
            $stdin.Close()
        }
    }
    $proc.WaitForExit()
    $exitCode = $proc.ExitCode
    $stderr = $stderrTask.GetAwaiter().GetResult()
    if ($stderr.Length -gt 0) {
        $logWriter.WriteLine('[STDERR]')
        $logWriter.WriteLine($stderr.TrimEnd())
    }
    if ($exitCode -eq 0 -and $inputError) { throw $inputError }
} finally {
    if ($started -and -not $proc.HasExited) {
        try { $proc.Kill() } catch [InvalidOperationException] { }
    }
    $proc.Dispose()
    if ($logWriter) { $logWriter.Dispose() }
    if ($logStream) { $logStream.Dispose() }
    [Console]::InputEncoding = $previousInputEncoding
    [Console]::OutputEncoding = $previousOutputEncoding
}

"CODEX_EXIT=$exitCode"
"CODEX_THREAD_ID=$threadId"
if ($exitCode -ne 0) {
    "CODEX_STDERR_HEAD=$(Limit-OneLine $stderr.TrimEnd() 500)"
}
exit $exitCode
