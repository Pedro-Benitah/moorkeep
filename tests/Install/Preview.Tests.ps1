# -WhatIf previews, run the way the documentation runs them: a separate
# "powershell -File" process. Running the script inside the test session hides
# problems, because preference variables do not propagate the same way.

BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'TestHelpers.psm1') -Force
    $repository = Get-RepositoryRoot
    $version = ([System.IO.File]::ReadAllText((Join-Path $repository 'VERSION'))).Trim()
    $work = New-TestDirectory -Label 'preview'
    $out = Join-Path $work 'out'
    & (Join-Path $repository 'scripts\dev\Build-Release.ps1') -OutputDirectory $out | Out-Null
    $zip = Join-Path $out "moorkeep-$version.zip"
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, (Join-Path $work 'extracted'))
    $package = Join-Path $work "extracted\moorkeep-$version"
    $powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

    function Invoke-Script([string]$Script, [string]$Arguments) {
        Invoke-TestProcess -FilePath $powershell -WorkingDirectory $work -Environment @{ PSModulePath = $null } `
            -Arguments "-NoProfile -ExecutionPolicy RemoteSigned -File `"$Script`" $Arguments"
    }

    function Get-Snapshot([string]$Directory) {
        if (-not (Test-Path -LiteralPath $Directory)) { return '' }
        @(Get-ChildItem -LiteralPath $Directory -Recurse -File | Sort-Object FullName |
                ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" }) -join "`n"
    }

    $installed = Join-Path $work 'installed\Moorkeep'
    $first = Invoke-Script (Join-Path $package 'scripts\Install.ps1') "-InstallRoot `"$installed`" -ConfigPath `"$work\config.json`""
    if ($first.ExitCode -ne 0) { throw "Setup install failed: $($first.Output)" }
}

AfterAll { Remove-TestDirectory $work }

Describe 'Previews with -WhatIf, as documented' {
    It 'previews an installation from a release package without errors or changes' {
        $target = Join-Path $work 'never-created\Moorkeep'

        $run = Invoke-Script (Join-Path $package 'scripts\Install.ps1') "-InstallRoot `"$target`" -ConfigPath `"$work\new-config.json`" -DesktopShortcut -DesktopPath `"$work`" -WhatIf"

        $run.ExitCode | Should -Be 0 -Because $run.Output
        $run.Output | Should -Match 'Would create or update:'
        $run.Output | Should -Match 'Would create shortcut:'
        $run.Output | Should -Not -Match 'FullyQualifiedErrorId'
        Test-Path -LiteralPath $target | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $work 'Moorkeep.lnk') | Should -BeFalse
    }

    It 'previews <name> without errors or changes' -ForEach @(
        @{ name = 'an update'; script = 'Update.ps1' }
        @{ name = 'an uninstall'; script = 'Uninstall.ps1' }
    ) {
        $arguments = "-InstallRoot `"$installed`" -WhatIf"
        if ($script -eq 'Update.ps1') { $arguments += " -PackagePath `"$zip`" -ChecksumPath `"$out\SHA256SUMS.txt`"" }
        else { $arguments += " -ConfigPath `"$work\config.json`" -StateDirectory `"$work\state`"" }
        $before = Get-Snapshot $installed

        $run = Invoke-Script (Join-Path $installed "versions\$version\scripts\$script") $arguments

        $run.ExitCode | Should -Be 0 -Because $run.Output
        $run.Output | Should -Not -Match 'FullyQualifiedErrorId'
        Get-Snapshot $installed | Should -Be $before
    }

    It 'previews a rollback to the previous version without errors or changes' {
        # A synthetic previous version: a copy of this one under an older number.
        $older = Join-Path $installed 'versions\0.0.9'
        Copy-Item -LiteralPath (Join-Path $installed "versions\$version") -Destination $older -Recurse
        $manifest = Join-Path $older 'Moorkeep\Moorkeep.psd1'
        $text = [System.IO.File]::ReadAllText($manifest) -replace "ModuleVersion\s+= '[\d.]+'", "ModuleVersion     = '0.0.9'"
        [System.IO.File]::WriteAllText($manifest, $text, (New-Object System.Text.UTF8Encoding($true)))
        . (Join-Path $repository 'scripts\lib\Install.Common.ps1')
        Write-Utf8File -Path (Join-Path $older 'files.sha256') -Content ((@(Get-FileManifest -Directory $older) -join "`n") + "`n")
        Write-Utf8File -Path (Join-Path $installed 'previous.txt') -Content "0.0.9`r`n"
        $before = Get-Snapshot $installed

        $run = Invoke-Script (Join-Path $installed "versions\$version\scripts\Rollback.ps1") "-InstallRoot `"$installed`" -WhatIf"

        $run.ExitCode | Should -Be 0 -Because $run.Output
        $run.Output | Should -Not -Match 'FullyQualifiedErrorId'
        Get-Snapshot $installed | Should -Be $before
    }
}
