<#
.SYNOPSIS
    Removes Moorkeep, and only Moorkeep.
.DESCRIPTION
    Deletes the launcher files and the shortcuts it created (restoring any it had
    replaced). Claude Code, its configuration folders, credentials, history and
    sessions are never touched. Launcher preferences are kept unless
    -RemoveUserData is given. Run with -WhatIf to preview.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [string]$InstallRoot,
    [switch]$RemoveUserData,
    [string]$ConfigPath,
    [string]$StateDirectory
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Install.Common.ps1')

if (-not $InstallRoot) { $InstallRoot = Get-DefaultInstallRoot }
$InstallRoot = Resolve-FullPath -Path $InstallRoot
Assert-MoorkeepRoot -InstallRoot $InstallRoot
$shim = Join-Path $InstallRoot 'moorkeep.cmd'
$versions = Join-Path $InstallRoot 'versions'
if ((Test-Path -LiteralPath $versions) -and (Test-ContainsReparsePoint -Path $versions)) {
    throw "'$versions' contains a junction or symbolic link. Nothing was removed; delete the link by hand first."
}

$record = Get-InstallRecord -InstallRoot $InstallRoot
# With a damaged record the originals may still be needed: keep every backup.
$keepBackups = $record.damaged
foreach ($shortcut in $record.shortcuts) {
    $target = Get-ShortcutTarget -Path $shortcut.path
    if ($null -ne $target -and -not [string]::Equals($target, $shim, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Host "Left as is (it no longer points to Moorkeep): $($shortcut.path)"
        if ($shortcut.backup) { $keepBackups = $true }
        continue
    }
    if ($shortcut.backup -and (Test-Path -LiteralPath $shortcut.backup)) {
        if ($PSCmdlet.ShouldProcess($shortcut.path, 'Restore the original shortcut')) {
            Copy-Item -LiteralPath $shortcut.backup -Destination $shortcut.path -Force
        }
    }
    elseif ($null -ne $target) {
        if ($PSCmdlet.ShouldProcess($shortcut.path, 'Delete shortcut')) { Remove-Item -LiteralPath $shortcut.path -Force }
    }
}

if ($PSCmdlet.ShouldProcess($InstallRoot, 'Delete Moorkeep program files')) {
    Remove-OwnedDirectory -InstallRoot $InstallRoot -Path $versions
    $backups = Join-Path $InstallRoot 'backups'
    if (-not $keepBackups) { Remove-OwnedDirectory -InstallRoot $InstallRoot -Path $backups }
    foreach ($name in 'moorkeep.cmd', 'moorkeep.ps1', 'current.txt', 'previous.txt', $script:RecordName, $script:MarkerName) {
        $file = Join-Path $InstallRoot $name
        if (Test-Path -LiteralPath $file -PathType Leaf) { Remove-Item -LiteralPath $file -Force }
    }
    if (@(Get-ChildItem -LiteralPath $InstallRoot -Force).Count -eq 0) { Remove-Item -LiteralPath $InstallRoot -Force }
    else { Write-Host "Files that Moorkeep did not create (or shortcut backups still needed) remain in $InstallRoot" }
}

if (-not $ConfigPath) {
    $ConfigPath = $env:MOORKEEP_CONFIG
    if (-not $ConfigPath) { $ConfigPath = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Moorkeep\config.json' }
}
if (-not $StateDirectory) {
    $StateDirectory = $env:MOORKEEP_STATE_DIR
    if (-not $StateDirectory) { $StateDirectory = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Moorkeep' }
}

if ($RemoveUserData) {
    $files = @($ConfigPath, (Join-Path $StateDirectory 'state.json'))
    $configParent = Split-Path -Parent (Resolve-FullPath -Path $ConfigPath)
    if (Test-Path -LiteralPath $configParent) {
        $leaf = Split-Path -Leaf $ConfigPath
        $files += @(Get-ChildItem -LiteralPath $configParent -File | Where-Object { $_.Name.StartsWith("$leaf.bak-") } | ForEach-Object { $_.FullName })
    }
    foreach ($file in $files) {
        if ((Test-Path -LiteralPath $file -PathType Leaf) -and $PSCmdlet.ShouldProcess($file, 'Delete launcher preference file')) {
            Remove-Item -LiteralPath $file -Force
        }
    }
    foreach ($folder in $configParent, $StateDirectory) {
        if ((Test-Path -LiteralPath $folder) -and (Split-Path -Leaf $folder) -eq 'Moorkeep' -and @(Get-ChildItem -LiteralPath $folder -Force).Count -eq 0) {
            if ($PSCmdlet.ShouldProcess($folder, 'Delete empty folder')) { Remove-Item -LiteralPath $folder -Force }
        }
    }
}
else {
    Write-Host "Launcher preferences were kept ($ConfigPath). Use -RemoveUserData to delete them."
}
if (-not $WhatIfPreference) { Write-Host 'Moorkeep was removed. Claude Code, its profiles and sessions were not touched.' }
