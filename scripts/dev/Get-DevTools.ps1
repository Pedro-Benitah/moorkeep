<#
.SYNOPSIS
    Downloads the pinned development tools into .tools/, verifying each hash.
.DESCRIPTION
    Nothing is installed globally and no profile or policy is changed. A hash
    mismatch aborts before anything is extracted.
#>
[CmdletBinding()]
param([switch]$IncludeGitleaks)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$tools = Join-Path $root '.tools'

$packages = @(
    @{
        Name      = 'Pester'
        Version   = '6.2.0'
        Url       = 'https://www.powershellgallery.com/api/v2/package/Pester/6.2.0'
        Algorithm = 'SHA512'
        Hash      = 'u9nl8XG2uMv86c1fQYOsnKcfs8acGWTWuhxyjIm0DqLdq5vR/q9dzPqrNf0rZ36gzXcF3yCs0kH53FjQ+fsT6A=='
        Target    = 'modules\Pester\6.2.0'
    }
    @{
        Name      = 'PSScriptAnalyzer'
        Version   = '1.25.0'
        Url       = 'https://www.powershellgallery.com/api/v2/package/PSScriptAnalyzer/1.25.0'
        Algorithm = 'SHA512'
        Hash      = '5/tXMmLmBLqymRSuYpIdJLl8L4i1GbQSd7QD72zhY/FLfRs23HNEmmjlrlqNlQKJGxDCZBMf0YE63ym/ExwWYw=='
        Target    = 'modules\PSScriptAnalyzer\1.25.0'
    }
)
if ($IncludeGitleaks) {
    $packages += @{
        Name      = 'gitleaks'
        Version   = '8.30.1'
        Url       = 'https://github.com/gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_windows_x64.zip'
        Algorithm = 'SHA256'
        Hash      = 'D29144DEFF3A68AA93CED33DDDF84B7FDC26070ADD4AA0F4513094C8332AFC4E'
        Target    = 'gitleaks\8.30.1'
    }
}

function Get-PackageHash([string]$Path, [string]$Algorithm) {
    if ($Algorithm -eq 'SHA256') { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
    $sha = [System.Security.Cryptography.SHA512]::Create()
    try { return [Convert]::ToBase64String($sha.ComputeHash([System.IO.File]::ReadAllBytes($Path))) }
    finally { $sha.Dispose() }
}

Add-Type -AssemblyName System.IO.Compression.FileSystem

foreach ($package in $packages) {
    $target = Join-Path $tools $package.Target
    $stamp = Join-Path $target '.verified'
    if (Test-Path -LiteralPath $stamp) {
        Write-Output "$($package.Name) $($package.Version): already present"
        continue
    }
    $downloadDirectory = Join-Path $tools "downloads\$($package.Name)-$($package.Version)"
    [void][System.IO.Directory]::CreateDirectory($downloadDirectory)
    $archive = Join-Path $downloadDirectory 'package.zip'
    Invoke-WebRequest -Uri $package.Url -OutFile $archive -UseBasicParsing

    $actual = Get-PackageHash -Path $archive -Algorithm $package.Algorithm
    if ($actual -cne $package.Hash) {
        Remove-Item -LiteralPath $archive -Force
        throw "Hash mismatch for $($package.Name) $($package.Version). Expected $($package.Hash), got $actual."
    }
    if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
    [System.IO.Compression.ZipFile]::ExtractToDirectory($archive, $target)
    Set-Content -LiteralPath $stamp -Value $package.Hash -Encoding ASCII
    Write-Output "$($package.Name) $($package.Version): downloaded and verified"
}
