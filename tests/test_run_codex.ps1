$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$runner = Join-Path $repo 'scripts\run_codex.ps1'
$installer = Join-Path $repo 'scripts\install.ps1'
$utf8 = New-Object Text.UTF8Encoding($false, $true)
$passed = 0
$group = 'setup'

function Check($Condition, $Message) {
    if (-not $Condition) { throw $Message }
}
function Equal($Actual, $Expected, $Message) {
    Check ($Actual -ceq $Expected) "$Message (expected [$Expected], got [$Actual])"
}
function Expect-Error([scriptblock]$Action, [string]$Fragment) {
    try { & $Action | Out-Null } catch {
        if ($_.Exception.Message.Contains($Fragment)) { return }
        throw
    }
    throw "Expected an error containing [$Fragment]"
}
function Pass {
    $script:passed++
    "PASS $group"
}
function Summary([string[]]$Lines) {
    $values = @{}
    foreach ($line in $Lines) {
        if ($line -cnotmatch '^([A-Z_]+)=(.*)$') { throw "Unexpected stdout: $line" }
        $values[$Matches[1]] = $Matches[2]
    }
    return $values
}
function Assert-Args([string]$Actual, [string[]]$Expected) {
    Equal $Actual (($Expected | ForEach-Object { Quote-WinArg $_ }) -join ' ') 'Codex argument order'
    Check (-not $Actual.Contains(('--dangerously-' + 'bypass-approvals-and-sandbox'))) 'Forbidden approval flag'
}

$tempParent = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')
$temp = Join-Path $tempParent ('autopilot-test-' + [guid]::NewGuid().ToString('N'))
$environment = @{}
foreach ($name in @('TEMP', 'TMP', 'CODEX_EXE', 'CODEX_AUTOPILOT_MODEL', 'CODEX_AUTOPILOT_SERVICE_TIER',
        'CODEX_AUTOPILOT_SCRATCH', 'AUTOPILOT_TEST_STUB', 'AUTOPILOT_TEST_PROMPT', 'AUTOPILOT_TEST_EXIT', 'AUTOPILOT_TEST_WORK')) {
    $environment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
$failed = $false

try {
    [void][IO.Directory]::CreateDirectory($temp)
    foreach ($name in $environment.Keys) { [Environment]::SetEnvironmentVariable($name, $null, 'Process') }
    $env:TEMP = $temp
    $env:TMP = $temp

    $group = 'PowerShell AST'
    $asts = @{}
    foreach ($path in @($runner, $installer, $PSCommandPath)) {
        $tokens = $null
        $errors = $null
        $asts[$path] = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
        Equal $errors.Count 0 "Parser errors for $path"
    }
    Pass

    $group = 'Windows argument quoting'
    $quoteAst = $asts[$runner].Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Quote-WinArg'
    }, $true)
    . ([scriptblock]::Create($quoteAst.Extent.Text))
    $chinese = -join ([char[]]@(0x4E2D, 0x6587, 0x6D4B, 0x8BD5))
    foreach ($case in @(
        @{ Value = ''; Expected = '""' }
        @{ Value = 'two words'; Expected = '"two words"' }
        @{ Value = 'a"b'; Expected = '"a\"b"' }
        @{ Value = 'a\"b'; Expected = '"a\\\"b"' }
        @{ Value = 'C:\plain\'; Expected = 'C:\plain\' }
        @{ Value = 'C:\two words\'; Expected = '"C:\two words\\"' }
        @{ Value = $chinese; Expected = $chinese }
        @{ Value = "$chinese space"; Expected = '"' + $chinese + ' space"' }
    )) {
        Equal (Quote-WinArg $case.Value) $case.Expected 'Quoted argument'
    }
    Pass

    $work = Join-Path $temp "$chinese work (x) & 100%PATH%!^"
    $extra = Join-Path $temp 'extra repository'
    [void][IO.Directory]::CreateDirectory($work)
    [void][IO.Directory]::CreateDirectory($extra)
    $prompt = Join-Path $temp 'prompt.txt'
    $promptText = $chinese + [Environment]::NewLine + [char]0xD83D + [char]0xDE80 + ('z' * 131072)
    [IO.File]::WriteAllText($prompt, $promptText, (New-Object Text.UTF8Encoding($true)))
    $dummy = Join-Path $temp 'dummy.exe'
    [IO.File]::WriteAllBytes($dummy, [byte[]]@())
    $base = @{ Workdir = $work; PromptFile = $prompt; CodexExe = $dummy }
    $scratch = Join-Path $temp 'codex-autopilot'
    $expectedReply = Join-Path $scratch '_codex_last.txt'

    $group = 'Dry run defaults and prompt bytes'
    $result = Summary (& $runner @base -DryRun)
    Equal $LASTEXITCODE 0 'Dry run exit'
    Equal $result.Count 7 'Dry run key count'
    Equal $result.DRY_RUN 'true' 'Dry run marker'
    Equal $result.CODEX_EXE $dummy 'Explicit executable'
    Equal $result.CODEX_LIVE_LOG (Join-Path $scratch 'codex_live.log') 'Default log'
    Equal $result.CODEX_LAST_REPLY $expectedReply 'Default reply'
    Equal $result.CODEX_SESSION_ID_FILE (Join-Path $scratch '_codex_session_id.txt') 'Default session file'
    Equal $result.CODEX_PROMPT_BYTES ([string]$utf8.GetByteCount($promptText)) 'UTF-8 byte count without BOM'
    Assert-Args $result.CODEX_ARGS @('exec', '-C', $work, '--approve-for-me', '--thread-source', 'vscode',
        '-c', 'model_reasoning_effort="medium"', '--json', '-o', $expectedReply, '-')
    Check (-not (Test-Path -LiteralPath $scratch)) 'Dry run created scratch files'
    Pass

    $group = 'Dry run explicit overrides'
    $options = @{
        Model = 'o3'; ServiceTier = 'priority'; Effort = 'high'; ApprovalMode = 'full-auto'
        AddDirs = @($extra, '', ' '); NoDesktopSidebar = $true
    }
    $result = Summary (& $runner @base @options -DryRun)
    Assert-Args $result.CODEX_ARGS @('exec', '-C', $work, '--add-dir', $extra, '--full-auto',
        '-m', 'o3', '-c', 'service_tier="priority"', '-c', 'model_reasoning_effort="high"',
        '--json', '-o', $expectedReply, '-')
    Pass

    $group = 'Dry run environment fallbacks and validation'
    $env:CODEX_EXE = $dummy
    $env:CODEX_AUTOPILOT_MODEL = 'example-model'
    $env:CODEX_AUTOPILOT_SERVICE_TIER = 'flex'
    $env:CODEX_AUTOPILOT_SCRATCH = Join-Path $temp 'custom scratch'
    $result = Summary (& $runner -Workdir $work -PromptFile $prompt -Effort '' -DryRun)
    Equal $result.CODEX_EXE $dummy 'Environment executable'
    Equal $result.CODEX_LIVE_LOG (Join-Path $env:CODEX_AUTOPILOT_SCRATCH 'codex_live.log') 'Environment scratch'
    Assert-Args $result.CODEX_ARGS @('exec', '-C', $work, '--approve-for-me', '--thread-source', 'vscode',
        '-m', 'example-model', '-c', 'service_tier="flex"', '--json', '-o',
        (Join-Path $env:CODEX_AUTOPILOT_SCRATCH '_codex_last.txt'), '-')
    $env:CODEX_AUTOPILOT_SERVICE_TIER = 'invalid'
    Expect-Error { & $runner @base -DryRun } 'CODEX_AUTOPILOT_SERVICE_TIER'
    $env:CODEX_AUTOPILOT_SERVICE_TIER = 'flex'
    Expect-Error { & $runner @base -ApprovalMode ('dangerously-' + 'bypass-approvals-and-sandbox') -DryRun } 'ApprovalMode'
    Expect-Error { & $runner @base -LastReplyFile $prompt -DryRun } 'distinct paths'
    Check (-not (Test-Path -LiteralPath $env:CODEX_AUTOPILOT_SCRATCH)) 'Dry run created custom scratch files'
    Remove-Item Env:CODEX_EXE, Env:CODEX_AUTOPILOT_MODEL, Env:CODEX_AUTOPILOT_SERVICE_TIER, Env:CODEX_AUTOPILOT_SCRATCH
    Pass

    $group = 'Dry run resume'
    $resumeId = 'thread_test_123' + [char]13 + [char]10
    $result = Summary (& $runner @base -ResumeId $resumeId -DryRun)
    Equal $LASTEXITCODE 0 'Resume dry run exit'
    Assert-Args $result.CODEX_ARGS @('exec', '-C', $work, '--approve-for-me',
        '-c', 'model_reasoning_effort="medium"', 'resume', 'thread_test_123', '--json', '-o', $expectedReply, '-')
    Pass

    $group = 'Offline native stub build'
    $source = @"
using System;
using System.IO;
using System.Text;

public static class CodexStub
{
    private static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
    private const string Text = "\u4e2d\u6587\u6d4b\u8bd5";

    public static int Main(string[] args)
    {
        Console.InputEncoding = Utf8;
        Console.OutputEncoding = Utf8;
        string work = Environment.GetEnvironmentVariable("AUTOPILOT_TEST_WORK");
        if (args.Length != 12 || args[0] != "exec" || args[1] != "-C" ||
            !String.Equals(work, args[2], StringComparison.OrdinalIgnoreCase) ||
            args[3] != "--approve-for-me" || args[4] != "--thread-source" || args[5] != "vscode" ||
            args[6] != "-c" || args[7] != "model_reasoning_effort=\"medium\"" ||
            args[8] != "--json" || args[9] != "-o" || args[11] != "-")
        {
            Console.Error.WriteLine("Unexpected argv " + String.Join(" | ", args));
            return 90;
        }

        if (Environment.GetEnvironmentVariable("AUTOPILOT_TEST_EXIT") == "2")
        {
            Console.Error.WriteLine("stub failed " + Text);
            return 2;
        }

        // Fill stdout before reading stdin to exercise simultaneous I/O.
        Console.WriteLine("{\"type\":\"item.updated\",\"padding\":\"" + new string('p', 131072) + "\"}");
        if (Console.In.ReadToEnd() != File.ReadAllText(
            Environment.GetEnvironmentVariable("AUTOPILOT_TEST_PROMPT"), Utf8))
        {
            Console.Error.WriteLine("Prompt mismatch");
            return 91;
        }

        Console.WriteLine("{\"type\":\"thread.started\",\"thread_id\":\"thread_test_123\"}");
        Console.WriteLine("{\"type\":\"item.started\",\"item\":{\"type\":\"command_execution\",\"command\":\"echo " + Text + "\"}}");
        Console.WriteLine("{\"type\":\"item.completed\",\"item\":{\"type\":\"command_execution\",\"command\":\"echo " + Text + "\",\"exit_code\":0}}");
        Console.WriteLine("{\"type\":\"item.completed\",\"item\":{\"type\":\"file_change\",\"changes\":[{\"path\":\"" + Text + ".txt\"},{\"path\":\"other.txt\"}]}}");
        Console.WriteLine("{\"type\":\"item.completed\",\"item\":{\"type\":\"agent_message\",\"text\":\"" + Text + "\"}}");
        Console.WriteLine("{\"type\":\"turn.completed\",\"usage\":{\"input_tokens\":12,\"cached_input_tokens\":0,\"output_tokens\":3}}");
        Console.WriteLine("plain " + Text);
        File.WriteAllText(args[10], Text, Utf8);
        return 0;
    }
}
"@
    $stub = Join-Path $temp 'stub.exe'
    $stubSource = Join-Path $temp 'stub.cs'
    $buildScript = Join-Path $temp 'build-stub.ps1'
    [IO.File]::WriteAllText($stubSource, $source, $utf8)
    [IO.File]::WriteAllLines($buildScript, [string[]]@(
        'param($Source, $Destination)'
        '$ErrorActionPreference = "Stop"'
        'Add-Type -Path $Source -OutputAssembly $Destination -OutputType ConsoleApplication'
    ), $utf8)
    $windowsPowerShell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    & $windowsPowerShell -NoProfile -ExecutionPolicy Bypass -File $buildScript $stubSource $stub
    Equal $LASTEXITCODE 0 'Stub compiler exit'
    Check ([IO.File]::Exists($stub)) 'Native stub missing'
    $env:AUTOPILOT_TEST_STUB = $stub
    $env:AUTOPILOT_TEST_PROMPT = $prompt
    $env:AUTOPILOT_TEST_WORK = $work
    $batch = Join-Path $temp "$chinese (shim) & 100%PATH%!^.cmd"
    [IO.File]::WriteAllLines($batch, [string[]]@('@echo off', '"%AUTOPILOT_TEST_STUB%" %*'), $utf8)
    Pass

    $group = 'Batch dry run leaves existing log intact'
    $existingLog = Join-Path $temp 'existing log.txt'
    [IO.File]::WriteAllText($existingLog, 'keep me', $utf8)
    $result = Summary (& $runner -Workdir $work -PromptFile $prompt -CodexExe $batch -LiveLog $existingLog -DryRun)
    Equal $LASTEXITCODE 0 'Batch dry run exit'
    $expectedArgs = @('exec', '-C', $work, '--approve-for-me', '--thread-source', 'vscode',
        '-c', 'model_reasoning_effort="medium"', '--json', '-o', (Join-Path $temp '_codex_last.txt'), '-')
    Equal $result.CODEX_ARGS (($expectedArgs | ForEach-Object { Quote-WinArg $_ -AlwaysQuote }) -join ' ') 'Batch dry run arguments'
    Equal ([IO.File]::ReadAllText($existingLog, $utf8)) 'keep me' 'Existing log'
    $invalidOutput = Join-Path $temp 'invalid".txt'
    Expect-Error { & $runner -Workdir $work -PromptFile $prompt -CodexExe $batch -LastReplyFile $invalidOutput -DryRun } 'path'
    Pass

    foreach ($entry in @(@{ Name = 'native .exe'; Path = $stub }, @{ Name = 'batch .cmd'; Path = $batch })) {
        $group = "Streaming UTF-8 with $($entry.Name)"
        $live = Join-Path $work 'bridge\codex_live.log'
        $reply = Join-Path (Split-Path -Parent $live) '_codex_last.txt'
        $idFile = Join-Path (Split-Path -Parent $live) '_codex_session_id.txt'
        $result = Summary (& $runner -Workdir $work -PromptFile $prompt -CodexExe $entry.Path -LiveLog $live)
        Equal $LASTEXITCODE 0 "$($entry.Name) child exit $($result.CODEX_STDERR_HEAD)"
        Equal $result.CODEX_EXIT '0' 'Exit summary'
        Equal $result.CODEX_THREAD_ID 'thread_test_123' 'Thread summary'
        Equal ([IO.File]::ReadAllText($idFile, $utf8)) 'thread_test_123' 'Session ID file'
        Equal ([IO.File]::ReadAllText($reply, $utf8)) $chinese 'UTF-8 reply file'
        $log = $utf8.GetString([IO.File]::ReadAllBytes($live))
        Check ($log -match '^\[\d{2}:\d{2}:\d{2}\]') 'UTF-8 log starts with a timestamp and has no BOM'
        foreach ($entryText in @(
            'thread.started id=thread_test_123'
            "item.started command_execution echo $chinese"
            "item.completed command_execution echo $chinese exit_code=0"
            "item.completed file_change $chinese.txt, other.txt"
            "item.completed agent_message $chinese"
            'turn.completed input_tokens=12 cached_input_tokens=0 output_tokens=3'
            "RAW plain $chinese"
        )) {
            Check ($log.Contains($entryText)) "Missing log entry: $entryText"
        }
        Pass
    }

    $group = 'Nonzero exit, stderr and stale bridge cleanup'
    $env:AUTOPILOT_TEST_EXIT = '2'
    $result = Summary (& $runner -Workdir $work -PromptFile $prompt -CodexExe $batch -LiveLog $live)
    Equal $LASTEXITCODE 2 "Child failure exit $($result.CODEX_STDERR_HEAD)"
    Equal $result.CODEX_EXIT '2' 'Failure summary'
    Equal $result.CODEX_THREAD_ID '' 'Failure thread ID'
    Equal $result.CODEX_STDERR_HEAD "stub failed $chinese" 'Failure stderr head'
    Check (([IO.File]::ReadAllText($live, $utf8)).Contains("[STDERR]" + [Environment]::NewLine + "stub failed $chinese")) 'Failure stderr log'
    Check (-not [IO.File]::Exists($reply) -and -not [IO.File]::Exists($idFile)) 'Stale bridge files survived failure'
    Pass

    $group = 'Resumed failure preserves session ID and clears stale reply'
    $resumeFailure = Join-Path $temp 'resume-failure.cmd'
    [IO.File]::WriteAllLines($resumeFailure, [string[]]@('@echo off', 'exit /b 2'), $utf8)
    [IO.File]::WriteAllText($idFile, $resumeId, $utf8)
    [IO.File]::WriteAllText($reply, 'stale reply', $utf8)
    $savedId = Get-Content -LiteralPath $idFile -Raw -Encoding UTF8
    $result = Summary (& $runner -Workdir $work -PromptFile $prompt -CodexExe $resumeFailure -LiveLog $live -ResumeId $savedId)
    Equal $LASTEXITCODE 2 'Resumed failure exit'
    Equal $result.CODEX_EXIT '2' 'Resumed failure summary'
    Equal $result.CODEX_THREAD_ID 'thread_test_123' 'Resumed thread summary'
    Equal ([IO.File]::ReadAllText($idFile, $utf8)) $resumeId 'Existing session file preserved verbatim'
    Check (-not [IO.File]::Exists($reply)) 'Stale reply survived resumed failure'
    Pass

    $globalRoot = Join-Path $temp 'global\skills'
    foreach ($case in @(
        @{ Scope = 'Global'; Options = @{ GlobalRoot = $globalRoot }; Root = $globalRoot }
        @{ Scope = 'Workspace'; Options = @{ WorkspaceRoot = $work }; Root = (Join-Path $work '.agents\skills') }
    )) {
        $group = "Installer $($case.Scope) lifecycle"
        $flags = $case.Options
        $flags.Scope = $case.Scope
        $target = Join-Path $case.Root 'codex-autopilot'
        & $installer @flags | Out-Null
        $installed = @(Get-ChildItem -LiteralPath $target -Recurse -Force -File |
            ForEach-Object { $_.FullName.Substring($target.Length + 1) } | Sort-Object)
        Equal ($installed -join '|') 'examples\CODEX_AUTOPILOT_PROFILE.example.md|scripts\run_codex.ps1|SKILL.md' 'Installed runtime files'
        Expect-Error { & $installer @flags } 'already exists'
        Remove-Item -LiteralPath (Join-Path $target 'SKILL.md')
        Expect-Error { & $installer @flags -Uninstall } 'SKILL.md is missing'
        & $installer @flags -Force | Out-Null
        $original = [IO.File]::ReadAllText((Join-Path $repo 'SKILL.md'), $utf8)
        Equal ([IO.File]::ReadAllText((Join-Path $target 'SKILL.md'), $utf8)) $original 'Refreshed skill'
        & $installer @flags -Uninstall | Out-Null
        Check (-not (Test-Path -LiteralPath $target)) 'Uninstall left a target directory'
        Pass
    }

    $group = 'Privacy and generalization scan'
    # Split forbidden literals so the scanner can inspect its own source.
    $private = @(
        ('[CD-Z]:[\\/]' + 'Users[\\/][^\\/\s]+')
        ('D:[\\/]' + 'Antigravity' + 'Data')
        ('E:[\\/]' + '(?:GN' + 'SS|and' + 'roid)')
        ('P' + 'PP_N' + 'TRIP|FTP' + 'Get')
        ('gpt' + '-6|\b(?:s' + 'ol|as' + 'tra|lu' + 'na|te' + 'rra)\b')
        ('\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b')
        ('[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}')
        ('\b(?:sk' + '-[a-z0-9_-]{16,}|gh' + '[pousr]_[a-z0-9_]{20,}|AK' + 'IA[A-Z0-9]{16})\b')
        ('-----BEGIN [A-Z ]*PRIVATE' + ' KEY-----')
    ) -join '|'
    $fileCount = 0
    $hitCount = 0
    $pending = New-Object 'Collections.Generic.Stack[string]'
    $pending.Push($repo)
    while ($pending.Count) {
        foreach ($item in Get-ChildItem -LiteralPath ($pending.Pop()) -Force) {
            # Git metadata is outside the publishable tree.
            if ($item.FullName -eq (Join-Path $repo '.git')) { continue }
            Check (-not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Privacy scan found a reparse point'
            if ($item.PSIsContainer) {
                $pending.Push($item.FullName)
                continue
            }
            $fileCount++
            $content = [IO.File]::ReadAllText($item.FullName, $utf8)
            $hits = [regex]::Matches($item.FullName.Substring($repo.Length) + [Environment]::NewLine + $content, $private, 'IgnoreCase').Count
            if ($hits) { "Privacy hits in $($item.Name): $hits" }
            $hitCount += $hits
        }
    }
    "PRIVACY_FILES=$fileCount"
    "PRIVACY_HITS=$hitCount"
    Equal $hitCount 0 'Private patterns'
    Pass
} catch {
    $failed = $true
    "FAIL $group - $($_.Exception.Message)"
    $_.ScriptStackTrace
} finally {
    foreach ($name in $environment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $environment[$name], 'Process')
    }
    if (Test-Path -LiteralPath $temp -PathType Container) {
        $resolved = (Get-Item -LiteralPath $temp -Force).FullName
        if ((Split-Path -Parent $resolved).TrimEnd('\') -ne $tempParent -or
            (Split-Path -Leaf $resolved) -notmatch '^autopilot-test-[0-9a-f]{32}$') {
            throw 'Unexpected temporary directory; cleanup refused.'
        }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}

"TESTS_PASSED=$passed"
if ($failed) { exit 1 }
exit 0
