# Stable PowerShell entry point of an installation. Use it for "exec": arguments
# reach claude without being re-read by cmd.exe.
#   & "$env:LOCALAPPDATA\Programs\Moorkeep\moorkeep.ps1" exec agents --json
# No param() block on purpose.

$ErrorActionPreference = 'Stop'
$callDepth = @(Get-PSCallStack).Count

$pointer = Join-Path $PSScriptRoot 'current.txt'
$version = ''
if (Test-Path -LiteralPath $pointer -PathType Leaf) { $version = ([System.IO.File]::ReadAllText($pointer)).Trim() }
$directory = Join-Path $PSScriptRoot "versions\$version"
if ($version -notmatch '^\d+\.\d+\.\d+\z' -or -not (Test-Path -LiteralPath (Join-Path $directory 'moorkeep.ps1') -PathType Leaf)) {
    Write-Host "[ERROR] The Moorkeep installation in '$PSScriptRoot' is incomplete. Run Install.ps1 again." -ForegroundColor Red
    exit 72
}

Import-Module (Join-Path $directory 'Moorkeep\Moorkeep.psd1') -Force
$arguments = @(Resolve-MoorkeepArgument -ScriptPath $PSCommandPath -Fallback $args -CallDepth $callDepth)
$result = @(Invoke-Moorkeep -ArgumentList $arguments -EntryScript (Join-Path $directory 'moorkeep.ps1'))
exit [int]$result[-1]
