<#
.SYNOPSIS
    Goes back: to the previous Moorkeep version, or to the shortcuts you had before.
.DESCRIPTION
    Without switches, swaps the active and previous versions after checking that the
    previous one is intact and starts. With -RestoreShortcuts, puts back every
    shortcut that Install.ps1 replaced. Configuration is not changed.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$InstallRoot,
    [switch]$RestoreShortcuts
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Install.Common.ps1')

if (-not $InstallRoot) { $InstallRoot = Get-DefaultInstallRoot }
$InstallRoot = Resolve-FullPath -Path $InstallRoot
Assert-MoorkeepRoot -InstallRoot $InstallRoot

if ($RestoreShortcuts) {
    $record = Get-InstallRecord -InstallRoot $InstallRoot
    $remaining = @()
    $restored = 0
    foreach ($shortcut in $record.shortcuts) {
        if (-not $shortcut.backup) { $remaining += $shortcut; continue }
        $target = Get-ShortcutTarget -Path $shortcut.path
        if ($null -ne $target -and -not [string]::Equals($target, (Join-Path $InstallRoot 'moorkeep.cmd'), [StringComparison]::OrdinalIgnoreCase)) {
            Write-Warning "Left as is (it no longer points to Moorkeep): $($shortcut.path)"
            $remaining += $shortcut
            continue
        }
        if (-not (Test-Path -LiteralPath $shortcut.backup)) {
            Write-Warning "Backup not found for $($shortcut.path): $($shortcut.backup)"
            $remaining += $shortcut
            continue
        }
        if ($PSCmdlet.ShouldProcess($shortcut.path, 'Restore the original shortcut')) {
            Copy-Item -LiteralPath $shortcut.backup -Destination $shortcut.path -Force
            Write-Host "Restored $($shortcut.path)"
            $restored++
        }
        else { $remaining += $shortcut }
    }
    if (-not $WhatIfPreference -and -not $record.damaged) {
        $record.shortcuts = $remaining
        Save-InstallRecord -InstallRoot $InstallRoot -Record $record
    }
    if ($restored -eq 0) { Write-Host 'No replaced shortcut was restored.' }
    return
}

$current = Get-PointerVersion -InstallRoot $InstallRoot
$previous = Get-PointerVersion -InstallRoot $InstallRoot -Name previous
if (-not $previous -or $previous -eq $current) { throw 'There is no previous version to return to.' }
$directory = Join-Path $InstallRoot "versions\$previous"
if (-not (Test-Path -LiteralPath $directory) -or -not (Test-FileManifest -Directory $directory) -or
    -not (Test-VersionDirectory -Directory $directory -Version $previous)) {
    throw "Version $previous is missing or damaged; staying on $current."
}
if ($PSCmdlet.ShouldProcess($InstallRoot, "Switch from $current to $previous")) {
    Set-PointerVersion -InstallRoot $InstallRoot -Name current -Version $previous
    if ($current) { Set-PointerVersion -InstallRoot $InstallRoot -Name previous -Version $current }
    Write-Host "Moorkeep now runs version $previous (was $current). Open windows keep their version until restarted."
}
