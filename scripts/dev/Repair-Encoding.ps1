<#
.SYNOPSIS
    Normalizes encodings: PowerShell files are UTF-8 with BOM and CRLF (Windows
    PowerShell 5.1 reads BOM-less files as ANSI), .cmd files are ASCII with CRLF.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

$files = foreach ($folder in 'src', 'scripts', 'tests') {
    Get-ChildItem -LiteralPath (Join-Path $root $folder) -Recurse -File |
        Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1', '.cmd' }
}
foreach ($file in $files) {
    $text = [System.IO.File]::ReadAllText($file.FullName)
    $normalized = ($text -replace "`r`n", "`n") -replace "`n", "`r`n"
    if ($file.Extension -eq '.cmd') {
        if ($normalized -match '[^\x00-\x7F]') { throw "$($file.FullName) must stay ASCII." }
        $encoding = New-Object System.Text.ASCIIEncoding
    }
    else {
        $encoding = New-Object System.Text.UTF8Encoding($true)
    }
    [System.IO.File]::WriteAllText($file.FullName, $normalized, $encoding)
}
Write-Output "Normalized $(@($files).Count) files."
