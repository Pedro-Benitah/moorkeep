<#
.SYNOPSIS
    Builds out/moorkeep-<version>.zip and out/SHA256SUMS.txt from an explicit list.
.DESCRIPTION
    Only the files listed here can reach a release.
#>
[CmdletBinding()]
param([string]$OutputDirectory)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $root 'scripts\lib\Install.Common.ps1')
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

if (-not $OutputDirectory) { $OutputDirectory = Join-Path $root 'out' }
$OutputDirectory = Resolve-FullPath -Path $OutputDirectory
$version = ([System.IO.File]::ReadAllText((Join-Path $root 'VERSION'))).Trim()
$name = "moorkeep-$version"

$files = @(
    'VERSION', 'LICENSE', 'README.md', 'README.pt-BR.md', 'CHANGELOG.md', 'SECURITY.md',
    'src/moorkeep.ps1', 'src/shim/moorkeep.cmd', 'src/shim/moorkeep.ps1',
    'scripts/Install.ps1', 'scripts/Uninstall.ps1', 'scripts/Rollback.ps1', 'scripts/Update.ps1',
    'scripts/lib/Install.Common.ps1',
    'docs/usage.md', 'docs/usage.pt-BR.md', 'docs/configuration.md', 'docs/config.example.json'
)
$modulePrefix = (Join-Path $root 'src\Moorkeep') + '\'
$files += @(Get-ChildItem -LiteralPath (Join-Path $root 'src\Moorkeep') -Recurse -File |
        Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1' } |
        ForEach-Object { 'src/Moorkeep/' + $_.FullName.Substring($modulePrefix.Length).Replace('\', '/') })

$staging = Join-Path ([System.IO.Path]::GetTempPath()) "moorkeep-build-$([Guid]::NewGuid().ToString('N'))"
$packageRoot = Join-Path $staging $name
try {
    foreach ($relative in $files) {
        $source = Join-Path $root $relative
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Release file missing: $relative" }
        $target = Join-Path $packageRoot $relative
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $target))
        [System.IO.File]::Copy($source, $target)
    }
    Set-TextFile -Path (Join-Path $packageRoot $script:ManifestName) -Content ((@(Get-FileManifest -Directory $packageRoot) -join "`n") + "`n")

    [void][System.IO.Directory]::CreateDirectory($OutputDirectory)
    $zip = Join-Path $OutputDirectory "$name.zip"
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
    $archive = [System.IO.Compression.ZipFile]::Open($zip, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        $prefix = (Resolve-FullPath -Path $staging) + '\'
        foreach ($file in Get-ChildItem -LiteralPath $packageRoot -Recurse -File | Sort-Object FullName) {
            # Forward slashes: the ZIP standard, unlike Compress-Archive in 5.1.
            $entry = (Resolve-FullPath -Path $file.FullName).Substring($prefix.Length).Replace('\', '/')
            [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, $entry)
        }
    }
    finally { $archive.Dispose() }

    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    Set-TextFile -Path (Join-Path $OutputDirectory 'SHA256SUMS.txt') -Content "$hash  $name.zip`n"
    Write-Output "Built $zip"
    Write-Output "SHA-256 $hash"
}
finally {
    if (Test-Path -LiteralPath $staging) { [System.IO.Directory]::Delete($staging, $true) }
}
