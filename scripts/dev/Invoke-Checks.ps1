<#
.SYNOPSIS
    Runs the quality gate: syntax, static analysis and the Pester suite.
.DESCRIPTION
    Exits non-zero if any step fails. Run Get-DevTools.ps1 first. The tests use a
    simulated claude executable and temporary folders only.
#>
[CmdletBinding()]
param(
    [ValidateSet('All', 'Analyze', 'Test')]
    [string]$Step = 'All',
    [string]$ResultPath
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$modules = Join-Path $root '.tools\modules'
$failures = @()

Write-Host "PowerShell $($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))"

if ($Step -in 'All', 'Test') {
    # Load the pinned Pester first. While analysing the tests, PSScriptAnalyzer
    # auto-loads whatever Pester is installed, and two versions cannot coexist.
    Import-Module (Join-Path $modules 'Pester\6.2.0\Pester.psd1') -Force
}

if ($Step -in 'All', 'Analyze') {
    $files = foreach ($folder in 'src', 'scripts', 'tests') {
        Get-ChildItem -LiteralPath (Join-Path $root $folder) -Recurse -File |
            Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1' }
    }
    $syntaxErrors = 0
    foreach ($file in $files) {
        $tokens = $null
        $parseErrors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$parseErrors)
        foreach ($parseError in @($parseErrors)) {
            Write-Host "$($file.FullName): $parseError"
            $syntaxErrors++
        }
    }
    Write-Host "Syntax: $(@($files).Count) files, $syntaxErrors errors"
    if ($syntaxErrors -gt 0) { $failures += 'syntax' }

    Import-Module (Join-Path $modules 'PSScriptAnalyzer\1.25.0\PSScriptAnalyzer.psd1') -Force
    $findings = @(foreach ($folder in 'src', 'scripts', 'tests') {
            $settings = Join-Path $root 'PSScriptAnalyzerSettings.psd1'
            if ($folder -eq 'tests') { $settings = Join-Path $root 'tests\PSScriptAnalyzerSettings.psd1' }
            Invoke-ScriptAnalyzer -Path (Join-Path $root $folder) -Recurse -Settings $settings
        })
    foreach ($finding in $findings) {
        Write-Host ('{0}:{1} [{2}] {3}: {4}' -f $finding.ScriptName, $finding.Line, $finding.Severity, $finding.RuleName, $finding.Message)
    }
    Write-Host "PSScriptAnalyzer: $($findings.Count) findings"
    if ($findings.Count -gt 0) { $failures += 'analyzer' }
}

if ($Step -in 'All', 'Test') {
    $configuration = New-PesterConfiguration
    $configuration.Run.Path = @(
        (Join-Path $root 'tests\Unit'),
        (Join-Path $root 'tests\Integration'),
        (Join-Path $root 'tests\Install'))
    $configuration.Run.PassThru = $true
    $configuration.Output.Verbosity = 'Normal'
    if ($ResultPath) {
        $configuration.TestResult.Enabled = $true
        $configuration.TestResult.OutputPath = $ResultPath
    }
    $result = Invoke-Pester -Configuration $configuration
    Write-Host "Pester: $($result.PassedCount) passed, $($result.FailedCount) failed, $($result.SkippedCount) skipped"
    if ($result.Result -ne 'Passed' -or $result.PassedCount -eq 0) { $failures += 'tests' }
}

if ($failures.Count -gt 0) {
    Write-Host "FAILED: $($failures -join ', ')"
    exit 1
}
Write-Host 'All checks passed.'
exit 0
