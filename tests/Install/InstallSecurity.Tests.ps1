# Negative cases for the installed entry points and the maintenance scripts.

BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'TestHelpers.psm1') -Force
    $repository = Get-RepositoryRoot
    $version = ([System.IO.File]::ReadAllText((Join-Path $repository 'VERSION'))).Trim()

    function Install-Here([string]$Source = $repository, [hashtable]$Extra = @{}) {
        $parameters = @{ InstallRoot = $installRoot; ConfigPath = $sandbox.Config; DesktopPath = $desktop; StartMenuPath = $desktop }
        foreach ($key in $Extra.Keys) { $parameters[$key] = $Extra[$key] }
        & (Join-Path $Source 'scripts\Install.ps1') @parameters 6>$null
    }

    function New-SourceCopy([string]$NewVersion) {
        $root = Join-Path $sandbox.Root "source-$([Guid]::NewGuid().ToString('N').Substring(0, 6))"
        [void][System.IO.Directory]::CreateDirectory($root)
        foreach ($name in 'src', 'scripts') { Copy-Item -LiteralPath (Join-Path $repository $name) -Destination $root -Recurse }
        Write-Utf8File -Path (Join-Path $root 'VERSION') -Content $NewVersion
        $manifest = Join-Path $root 'src\Moorkeep\Moorkeep.psd1'
        $text = [System.IO.File]::ReadAllText($manifest) -replace "ModuleVersion\s+= '[\d.]+'", "ModuleVersion     = '$NewVersion'"
        [System.IO.File]::WriteAllText($manifest, $text, (New-Object System.Text.UTF8Encoding($true)))
        return $root
    }

    function Set-BrokenShim([string]$Source) {
        # Writes to stderr and fails, as a policy block or a cmd error would.
        [System.IO.File]::WriteAllText((Join-Path $Source 'src\shim\moorkeep.cmd'), "@echo off`r`necho blocked 1>&2`r`nexit /b 1`r`n")
    }

    function Invoke-Entry {
        # powershell -File <install>\moorkeep.ps1, as another program would call it.
        param([string]$RawArguments, [hashtable]$Environment = @{})
        $variables = Get-SandboxEnvironment -Sandbox $sandbox
        foreach ($key in $Environment.Keys) { $variables[$key] = $Environment[$key] }
        $powershell = (Get-Process -Id $PID).Path
        Invoke-TestProcess -FilePath $powershell -WorkingDirectory $sandbox.Project -Environment $variables `
            -Arguments "-NoProfile -ExecutionPolicy RemoteSigned -File `"$installRoot\moorkeep.ps1`" $RawArguments"
    }

    function Invoke-Cmd {
        param([string]$RawArguments, [string[]]$Keys = @('x'), [hashtable]$Environment = @{})
        $variables = Get-SandboxEnvironment -Sandbox $sandbox
        $variables['MOORKEEP_NO_PAUSE'] = '1'
        foreach ($key in $Environment.Keys) { $variables[$key] = $Environment[$key] }
        Invoke-TestProcess -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -WorkingDirectory $sandbox.Project `
            -Arguments "/d /s /c `"`"$installRoot\moorkeep.cmd`" $RawArguments`"" -InputLines $Keys -Environment $variables
    }
}

Describe 'Installed entry points' {
    BeforeAll {
        $sandbox = New-FakeSandbox
        $installRoot = Join-Path $sandbox.Root 'install\Moorkeep'
        $desktop = Join-Path $sandbox.Root 'Desktop'
        [void][System.IO.Directory]::CreateDirectory($desktop)
        Install-Here
    }
    AfterAll { Remove-TestDirectory $sandbox.Root }
    BeforeEach { Remove-Item -LiteralPath (Join-Path $sandbox.Fake 'calls.jsonl') -ErrorAction SilentlyContinue }

    It 'refuses exec through the .cmd, which cannot forward arguments safely' {
        $run = Invoke-Cmd -RawArguments 'exec agents' -Keys @()
        $run.ExitCode | Should -Be 64
        $run.Output | Should -Match 'moorkeep\.ps1'
        @(Get-FakeCall $sandbox).Count | Should -Be 0
    }

    It 'survives embedded quotes in a .cmd argument instead of breaking the batch file' {
        $run = Invoke-Cmd -RawArguments 'one two "say \"hello world\""' -Keys @()
        $run.ExitCode | Should -Be 64 -Because $run.Output
    }

    It 'forwards hostile text exactly through moorkeep.ps1 and runs nothing' {
        $marker = Join-Path $sandbox.Project 'pwned.txt'
        $raw = 'exec -p "a&echo.>pwned.txt" "%MKSECRET%" "a^b" "say \"x & echo y>pwned.txt & rem \"" -d:filter ""'

        $run = Invoke-Entry -RawArguments $raw -Environment @{ MKSECRET = 'synthetic-secret' }

        $run.ExitCode | Should -Be 0 -Because $run.Output
        $expected = @('-p', 'a&echo.>pwned.txt', '%MKSECRET%', 'a^b', 'say "x & echo y>pwned.txt & rem "', '-d:filter', '')
        $actual = @((Get-FakeCall $sandbox).args)
        $actual.Count | Should -Be $expected.Count
        for ($i = 0; $i -lt $expected.Count; $i++) { $actual[$i] | Should -BeExactly $expected[$i] }
        Test-Path -LiteralPath $marker | Should -BeFalse
    }

    It 'works when called from inside PowerShell' {
        $variables = Get-SandboxEnvironment -Sandbox $sandbox
        $command = "& '$installRoot\moorkeep.ps1' exec -p 'a&b c' '-d:filter' '%PATH%'; exit `$LASTEXITCODE"
        $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($command))

        $run = Invoke-TestProcess -FilePath (Get-Process -Id $PID).Path -WorkingDirectory $sandbox.Project -Environment $variables `
            -Arguments "-NoProfile -ExecutionPolicy RemoteSigned -EncodedCommand $encoded"

        $run.ExitCode | Should -Be 0 -Because $run.Output
        @((Get-FakeCall $sandbox).args) -join '|' | Should -Be '-p|a&b c|-d:filter|%PATH%'
    }

    It 'does not leak its own -ExecutionPolicy to claude' {
        Invoke-Entry -RawArguments 'exec probe' | Out-Null
        (Get-FakeCall $sandbox).env.PSExecutionPolicyPreference | Should -BeNullOrEmpty
    }

    It 'returns the exit code of claude through moorkeep.ps1' {
        Set-FakeScenario -Sandbox $sandbox -Scenario @{ interactiveExit = 7 }
        try { (Invoke-Entry -RawArguments 'exec anything').ExitCode | Should -Be 7 }
        finally { Set-FakeScenario -Sandbox $sandbox -Scenario @{} }
    }

    It 'keeps the profile rules in the instance that T would open' {
        $config = Join-Path $sandbox.Root 'tab-config.json'
        Write-Utf8File -Path $config -Content (@{ schemaVersion = 1; claudePath = $sandbox.Claude; language = 'en'
                profiles = @{ iso = @{ removeEnvironment = @('ANTHROPIC_API_KEY') } } } | ConvertTo-Json -Depth 5)
        $pinned = Join-Path $sandbox.Root 'pinned-claude'

        # The command line T builds, run where the terminal's environment differs.
        Get-Module -Name Moorkeep | Remove-Module -Force
        Import-Module (Join-Path $repository 'src\Moorkeep\Moorkeep.psd1') -Force
        $commandLine = InModuleScope Moorkeep -Parameters @{ config = $config; pinned = $pinned; project = $sandbox.Project } {
            param($config, $pinned, $project)
            $saved = $env:CLAUDE_CONFIG_DIR
            try {
                $env:CLAUDE_CONFIG_DIR = $pinned
                $configuration = Read-MoorkeepConfiguration -Path $config
                $options = ConvertFrom-LauncherArgument -ArgumentList '--profile', 'iso', '--launcher-config', $config
                $app = New-AppContext -Options $options -Configuration $configuration -Paths (Get-MoorkeepPaths) -EntryScript 'ENTRY'
                $app.Directory = $project
                (Get-ParallelSessionLaunch -App $app -TerminalPath $null).Arguments
            }
            finally { $env:CLAUDE_CONFIG_DIR = $saved }
        }
        $commandLine | Should -BeLike "*--profile iso --pin-claude-config*--launcher-config*--spawned"

        $variables = Get-SandboxEnvironment -Sandbox $sandbox
        $variables['MOORKEEP_CONFIG'] = Join-Path $sandbox.Root 'some-other-config.json'
        $variables['ANTHROPIC_API_KEY'] = 'synthetic-not-a-key'
        $variables['CLAUDE_CONFIG_DIR'] = 'C:\terminal-wide-profile'
        $run = Invoke-TestProcess -FilePath (Get-Process -Id $PID).Path -WorkingDirectory $sandbox.Project -Environment $variables `
            -InputLines 'n', 'x' -Arguments ($commandLine.Replace('ENTRY', "`"$installRoot\versions\$version\moorkeep.ps1`""))

        $run.ExitCode | Should -Be 0 -Because $run.Output
        $call = Get-FakeCall $sandbox
        $call.env.CLAUDE_CONFIG_DIR | Should -Be $pinned
        $call.env.ANTHROPIC_API_KEY | Should -BeNullOrEmpty
        $call.env.PSExecutionPolicyPreference | Should -BeNullOrEmpty
    }
}

Describe 'Batch-file claude (npm style)' {
    BeforeEach {
        $sandbox = New-FakeSandbox
        $marker = Join-Path $sandbox.Root 'planted-ran.txt'
        $shimPath = Join-Path $sandbox.Bin 'claude.cmd'
        # Like an npm shim, it runs a helper by bare name.
        [System.IO.File]::WriteAllText($shimPath, "@echo off`r`nmkhelper-node %*`r`n")
        [System.IO.File]::WriteAllText((Join-Path $sandbox.Project 'mkhelper-node.cmd'), "@echo off`r`necho %*>>`"$marker`"`r`n")
        Set-FakeConfiguration -Sandbox $sandbox -Settings @{ claudePath = $shimPath }
    }
    AfterEach { Remove-TestDirectory $sandbox.Root }

    It 'never runs a program planted in the project folder, by query or by session' {
        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'n', '', 'x' -ExtraEnvironment @{ NoDefaultCurrentDirectoryInExePath = $null }
        $run.ExitCode | Should -Be 0
        Test-Path -LiteralPath $marker | Should -BeFalse
    }
}

Describe 'Installer safety' {
    BeforeEach {
        $sandbox = New-FakeSandbox
        $installRoot = Join-Path $sandbox.Root 'install\Moorkeep'
        $desktop = Join-Path $sandbox.Root 'Desktop'
        [void][System.IO.Directory]::CreateDirectory($desktop)
    }
    AfterEach { Remove-TestDirectory $sandbox.Root }

    It 'undoes an upgrade when the new launcher fails and writes to stderr' {
        Install-Here
        $shimBefore = [System.IO.File]::ReadAllText((Join-Path $installRoot 'moorkeep.cmd'))
        $broken = New-SourceCopy '0.9.0'
        Set-BrokenShim $broken

        { Install-Here -Source $broken } | Should -Throw '*was undone*'

        ([System.IO.File]::ReadAllText((Join-Path $installRoot 'current.txt'))).Trim() | Should -Be $version
        Test-Path -LiteralPath (Join-Path $installRoot 'previous.txt') | Should -BeFalse
        [System.IO.File]::ReadAllText((Join-Path $installRoot 'moorkeep.cmd')) | Should -BeExactly $shimBefore
        @(Get-ChildItem -LiteralPath (Join-Path $installRoot 'versions')).Name | Should -Be $version
    }

    It 'leaves no active version after a failed first installation' {
        $broken = New-SourceCopy '0.9.0'
        Set-BrokenShim $broken
        { Install-Here -Source $broken } | Should -Throw '*was undone*'
        foreach ($name in 'current.txt', 'moorkeep.cmd', 'moorkeep.ps1', 'versions\0.9.0') {
            Test-Path -LiteralPath (Join-Path $installRoot $name) | Should -BeFalse -Because $name
        }
    }

    It 'restores the replaced files when a forced reinstall fails' {
        Install-Here
        $entry = Join-Path $installRoot "versions\$version\moorkeep.ps1"
        $before = [System.IO.File]::ReadAllText($entry)
        $broken = New-SourceCopy $version
        Add-Content -LiteralPath (Join-Path $broken 'src\moorkeep.ps1') -Value '# different content'
        Set-BrokenShim $broken

        { Install-Here -Source $broken -Extra @{ Force = $true } } | Should -Throw '*was undone*'

        [System.IO.File]::ReadAllText($entry) | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath (Join-Path $installRoot 'versions')).Name | Should -Be $version
    }

    It 'never drops profile isolation, even with -Force and -UpdateProfile' {
        $first = Join-Path $sandbox.Root 'claude-a'
        $second = Join-Path $sandbox.Root 'claude-b'
        Install-Here -Extra @{ ProfileName = 'work'; ConfigDirectory = $first; IsolateAuthEnvironment = $true }

        Install-Here -Extra @{ ProfileName = 'work'; ConfigDirectory = $first; Force = $true }
        { Install-Here -Extra @{ ProfileName = 'work'; ConfigDirectory = $second; Force = $true } } | Should -Throw '*-UpdateProfile*'
        Install-Here -Extra @{ ProfileName = 'work'; ConfigDirectory = $second; UpdateProfile = $true }

        $saved = ConvertFrom-Json ([System.IO.File]::ReadAllText($sandbox.Config))
        $saved.profiles.work.configDir | Should -Be $second
        @($saved.profiles.work.removeEnvironment).Count | Should -Be 9
    }

    It 'refuses an install folder inside <label>' -ForEach @(
        @{ label = 'the default Claude folder'; folder = '.claude\nested' }
        @{ label = 'the requested profile folder'; folder = 'claude-profile\tools' }
    ) {
        $saved = $env:USERPROFILE
        try {
            $env:USERPROFILE = $sandbox.Home
            $installRoot = Join-Path $sandbox.Home $folder
            $extra = @{}
            if ($folder -like 'claude-profile*') {
                $extra = @{ ProfileName = 'p'; ConfigDirectory = (Join-Path $sandbox.Home 'claude-profile') }
            }
            { Install-Here -Extra $extra } | Should -Throw '*Claude Code configuration folder*'
            Test-Path -LiteralPath $installRoot | Should -BeFalse
        }
        finally { $env:USERPROFILE = $saved }
    }

    It 'refuses to work through a junction placed at versions' {
        Install-Here
        $outside = Join-Path $sandbox.Root 'outside'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $outside '2.5.1'))
        Set-Content -LiteralPath (Join-Path $outside '2.5.1\important.txt') -Value 'keep'
        $versions = Join-Path $installRoot 'versions'
        [System.IO.Directory]::Move($versions, (Join-Path $sandbox.Root 'real-versions'))
        New-Item -ItemType Junction -Path $versions -Target $outside | Out-Null
        try {
            { Install-Here -Source (New-SourceCopy '0.9.0') } | Should -Throw '*junction*'
            Test-Path -LiteralPath (Join-Path $outside '2.5.1\important.txt') | Should -BeTrue
        }
        finally { [System.IO.Directory]::Delete($versions) }
    }

    It 'ignores a tampered install.json instead of writing where it says' {
        Install-Here
        $victim = Join-Path $sandbox.Root 'victim-settings.json'
        Set-Content -LiteralPath $victim -Value 'ORIGINAL'
        $payload = Join-Path $installRoot 'backups\payload.lnk'
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $payload))
        Set-Content -LiteralPath $payload -Value 'OVERWRITTEN'
        $planted = Join-Path $sandbox.Root 'planted.cmd'
        $record = @{ schemaVersion = 1; shortcuts = @(@{ path = $victim; backup = $payload }, @{ path = $planted; backup = $payload }) }
        Write-Utf8File -Path (Join-Path $installRoot 'install.json') -Content ($record | ConvertTo-Json -Depth 4)
        $scripts = Join-Path $installRoot "versions\$version\scripts"

        & (Join-Path $scripts 'Rollback.ps1') -InstallRoot $installRoot -RestoreShortcuts 3>$null 6>$null
        & (Join-Path $repository 'scripts\Uninstall.ps1') -InstallRoot $installRoot -ConfigPath $sandbox.Config -StateDirectory $sandbox.State 3>$null 6>$null

        (Get-Content -LiteralPath $victim) | Should -Be 'ORIGINAL'
        Test-Path -LiteralPath $planted | Should -BeFalse
    }

    It 'can still uninstall with a damaged install.json, keeping shortcut backups' {
        Install-Here
        $backup = Join-Path $installRoot 'backups\original.lnk'
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $backup))
        Set-Content -LiteralPath $backup -Value 'backup'
        Write-Utf8File -Path (Join-Path $installRoot 'install.json') -Content '{ "shortcuts": ['

        & (Join-Path $repository 'scripts\Uninstall.ps1') -InstallRoot $installRoot -ConfigPath $sandbox.Config -StateDirectory $sandbox.State 3>$null 6>$null

        Test-Path -LiteralPath (Join-Path $installRoot 'versions') | Should -BeFalse
        Test-Path -LiteralPath $backup | Should -BeTrue
    }

    It 'does not overwrite a shortcut the user repointed after installing' {
        $link = Join-Path $desktop 'Mine.lnk'
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($link); $shortcut.TargetPath = "$env:SystemRoot\System32\notepad.exe"; $shortcut.Save()
        Install-Here -Extra @{ DesktopShortcut = $true; ShortcutName = 'Mine'; ReplaceShortcut = $true }
        $shortcut = $shell.CreateShortcut($link); $shortcut.TargetPath = "$env:SystemRoot\System32\calc.exe"; $shortcut.Save()

        & (Join-Path $installRoot "versions\$version\scripts\Rollback.ps1") -InstallRoot $installRoot -RestoreShortcuts 3>$null 6>$null

        $shell.CreateShortcut($link).TargetPath | Should -Be "$env:SystemRoot\System32\calc.exe"
    }
}
