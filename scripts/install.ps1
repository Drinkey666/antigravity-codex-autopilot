[CmdletBinding()]
param(
    [ValidateSet('Global', 'Workspace')][string]$Scope = 'Global',
    [string]$WorkspaceRoot = '',
    [string]$SkillName = 'codex-autopilot',
    [string]$GlobalRoot = '',
    [switch]$Force,
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'

function Test-SafePath {
    param([string]$Path)

    # Check each existing component before creating, copying, or removing files.
    $parent = Split-Path -Parent $Path
    if ($parent -and $parent -ne $Path) { Test-SafePath $parent }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Reparse points are unsupported in the installation path: $Path"
    }
}

if ($SkillName -notmatch '\A[a-zA-Z0-9][a-zA-Z0-9_-]*\z' -or
    $SkillName -match '\A(?:CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])\z') {
    throw 'SkillName must be a single Windows directory name using letters, digits, underscores, or hyphens.'
}

if ($Scope -eq 'Workspace') {
    if (-not $WorkspaceRoot -or -not (Test-Path -LiteralPath $WorkspaceRoot -PathType Container)) {
        throw 'Workspace scope requires -WorkspaceRoot to point to an existing directory.'
    }
    $root = Join-Path $WorkspaceRoot '.agents\skills'
} else {
    if (-not $GlobalRoot) { $GlobalRoot = Join-Path $env:USERPROFILE '.gemini\config\skills' }
    $root = $GlobalRoot
}
$root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($root)
$target = Join-Path $root $SkillName
if ((Split-Path -Parent $target) -ne $root.TrimEnd('\')) {
    # A drive root retains its final separator when returned by Split-Path.
    if ((Split-Path -Parent $target) -ne $root) { throw 'Installation target escaped the selected root.' }
}
Test-SafePath $target

$sourceRoot = Split-Path -Parent $PSScriptRoot
$targetItem = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
if ($targetItem -and -not $targetItem.PSIsContainer) {
    throw "The installation target is an existing file: $target"
}
if ($sourceRoot -eq $target -or $sourceRoot.StartsWith($target + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'The installer is running from inside the selected target. Use a separate checkout or choose a different target.'
}

if ($Uninstall) {
    if (-not $targetItem) {
        "Skill directory already absent: $target"
        return
    }
    if (-not $Force -and -not (Test-Path -LiteralPath (Join-Path $target 'SKILL.md') -PathType Leaf)) {
        throw "SKILL.md is missing from $target. Use -Force to remove this directory."
    }
    # Walk without descending into links, including links deeper in the tree.
    $pending = New-Object 'Collections.Generic.Stack[string]'
    $pending.Push($target)
    while ($pending.Count) {
        foreach ($item in Get-ChildItem -LiteralPath ($pending.Pop()) -Force) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Uninstall refused a reparse point: $($item.FullName)"
            }
            if ($item.PSIsContainer) { $pending.Push($item.FullName) }
        }
    }
    Remove-Item -LiteralPath $target -Recurse -Force
    "Uninstalled skill from $target"
    return
}

if ($targetItem -and -not $Force) {
    throw "Skill directory already exists: $target. Use -Force to refresh its runtime files."
}
$runtime = @('SKILL.md', 'scripts\run_codex.ps1', 'examples\CODEX_AUTOPILOT_PROFILE.example.md')
foreach ($relativePath in $runtime) {
    $source = Join-Path $sourceRoot $relativePath
    $destination = Join-Path $target $relativePath
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        throw "Runtime file missing from the checkout: $source"
    }
    Test-SafePath $destination
    if (Test-Path -LiteralPath $destination -PathType Container) {
        throw "A directory occupies the runtime file path: $destination"
    }
    $destinationParent = Split-Path -Parent $destination
    if (Test-Path -LiteralPath $destinationParent -PathType Leaf) {
        throw "A file occupies the runtime directory path: $destinationParent"
    }
}
foreach ($relativePath in $runtime) {
    $destination = Join-Path $target $relativePath
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
    [IO.File]::Copy((Join-Path $sourceRoot $relativePath), $destination, $Force.IsPresent)
}

"Installed skill in $target"
'Open a new Antigravity conversation in the project and ask it to use codex-autopilot.'
