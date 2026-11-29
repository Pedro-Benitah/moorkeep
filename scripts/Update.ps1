<#
.SYNOPSIS
    Updates Moorkeep from a release package you downloaded.
.DESCRIPTION
    There is no automatic or remote update. Download the .zip and SHA256SUMS.txt of
    a release, then run this script. The package is installed only if its hash
    matches; the previous version stays available for Rollback.ps1.
.EXAMPLE
    .\Update.ps1 -PackagePath .\moorkeep-0.2.0.zip -ChecksumPath .\SHA256SUMS.txt
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)][string]$PackagePath,
    [Parameter(Mandatory = $true)][string]$ChecksumPath,
    [string]$InstallRoot,
    [switch]$AllowDowngrade
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Install.Common.ps1')
Add-Type -AssemblyName System.IO.Compression.FileSystem

if (-not $InstallRoot) { $InstallRoot = Get-DefaultInstallRoot }
$InstallRoot = Resolve-FullPath -Path $InstallRoot
Assert-MoorkeepRoot -InstallRoot $InstallRoot
$PackagePath = Resolve-FullPath -Path $PackagePath
$ChecksumPath = Resolve-FullPath -Path $ChecksumPath

$name = Split-Path -Leaf $PackagePath
$expected = $null
foreach ($line in [System.IO.File]::ReadAllLines($ChecksumPath)) {
    if ($line -match '^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$' -and $Matches[2] -eq $name) { $expected = $Matches[1] }
}
if (-not $expected) { throw "'$ChecksumPath' has no SHA-256 for '$name'." }

# Work on a private copy so the file cannot change between the check and the use.
$work = Join-Path ([System.IO.Path]::GetTempPath()) "moorkeep-update-$([Guid]::NewGuid().ToString('N'))"
[void][System.IO.Directory]::CreateDirectory($work)
try {
    $copy = Join-Path $work 'package.zip'
    [System.IO.File]::Copy($PackagePath, $copy)
    $actual = (Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash
    if ($actual -ne $expected) { throw "Checksum mismatch for '$name'. The package was not installed." }

    $extracted = Join-Path $work 'content'
    $prefix = [System.IO.Path]::GetFullPath($extracted) + '\'
    $archive = [System.IO.Compression.ZipFile]::OpenRead($copy)
    try {
        foreach ($entry in $archive.Entries) {
            $target = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($extracted, $entry.FullName))
            if (-not $target.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                throw "The package contains a path outside the extraction folder: $($entry.FullName)"
            }
        }
    }
    finally { $archive.Dispose() }
    [System.IO.Compression.ZipFile]::ExtractToDirectory($copy, $extracted)

    $roots = @(Get-ChildItem -LiteralPath $extracted -Directory)
    if ($roots.Count -ne 1) { throw 'Unexpected package layout.' }
    $packageRoot = $roots[0].FullName
    if (-not (Test-FileManifest -Directory $packageRoot)) { throw 'The package content does not match its file manifest.' }
    $version = ([System.IO.File]::ReadAllText((Join-Path $packageRoot 'VERSION'))).Trim()
    if ($version -notmatch $script:VersionPattern) { throw "Invalid package version '$version'." }
    $current = Get-PointerVersion -InstallRoot $InstallRoot
    if ($current -and [version]$version -lt [version]$current -and -not $AllowDowngrade) {
        throw "The package ($version) is older than the installed version ($current). Use -AllowDowngrade or Rollback.ps1."
    }
    if ($PSCmdlet.ShouldProcess($InstallRoot, "Update Moorkeep $current -> $version")) {
        & (Join-Path $packageRoot 'scripts\Install.ps1') -InstallRoot $InstallRoot
    }
}
finally {
    if ((Test-Path -LiteralPath $work) -and -not (Test-ContainsReparsePoint -Path $work)) {
        [System.IO.Directory]::Delete($work, $true)
    }
}
