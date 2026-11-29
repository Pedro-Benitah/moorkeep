# Install, upgrade, rollback and uninstall in temporary folders, from a package
# produced by the real release script.

BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'TestHelpers.psm1') -Force
    $repository = Get-RepositoryRoot
    $version = ([System.IO.File]::ReadAllText((Join-Path $repository 'VERSION'))).Trim()
    $buildRoot = New-TestDirectory -Label 'build'
    & (Join-Path $repository 'scripts\dev\Build-Release.ps1') -OutputDirectory $buildRoot | Out-Null
    $zip = Join-Path $buildRoot "moorkeep-$version.zip"
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, (Join-Path $buildRoot 'extracted'))
    $package = Join-Path $buildRoot "extracted\moorkeep-$version"

    function New-Package([string]$NewVersion) {
        # A synthetic later release: same code, different version number.
        $root = Join-Path $buildRoot "pkg-$NewVersion-$([Guid]::NewGuid().ToString('N').Substring(0,6))\moorkeep-$NewVersion"
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $root))
        Copy-Item -LiteralPath $package -Destination $root -Recurse
        Remove-Item -LiteralPath (Join-Path $root 'files.sha256')
        Write-Utf8File -Path (Join-Path $root 'VERSION') -Content $NewVersion
        $manifest = Join-Path $root 'src\Moorkeep\Moorkeep.psd1'
        $text = [System.IO.File]::ReadAllText($manifest) -replace "ModuleVersion\s+= '[\d.]+'", "ModuleVersion     = '$NewVersion'"
        [System.IO.File]::WriteAllText($manifest, $text, (New-Object System.Text.UTF8Encoding($true)))
        return $root
    }

    function Add-PackageManifest([string]$Root) {
        . (Join-Path $repository 'scripts\lib\Install.Common.ps1')
        Write-Utf8File -Path (Join-Path $Root 'files.sha256') -Content ((@(Get-FileManifest -Directory $Root) -join "`n") + "`n")
    }

    function New-Zip([string]$Root, [string]$Name) {
        $target = Join-Path $buildRoot $Name
        [System.IO.Compression.ZipFile]::CreateFromDirectory($Root, $target, 'Optimal', $true)
        $sums = "$target.sha256"
        Write-Utf8File -Path $sums -Content ("{0}  {1}`n" -f (Get-FileHash -LiteralPath $target).Hash.ToLowerInvariant(), $Name)
        return [pscustomobject]@{ Zip = $target; Sums = $sums }
    }

    function Install-Here($Source = $package, [hashtable]$Extra = @{}) {
        $parameters = @{ InstallRoot = $installRoot; ConfigPath = $configPath; DesktopPath = $desktop; StartMenuPath = $startMenu }
        foreach ($key in $Extra.Keys) { $parameters[$key] = $Extra[$key] }
        & (Join-Path $Source 'scripts\Install.ps1') @parameters 6>$null
    }

    function Invoke-Shim([string]$Arguments, [hashtable]$Environment = @{}, [string[]]$Keys = @('x')) {
        $variables = Get-SandboxEnvironment -Sandbox $sandbox
        $variables['MOORKEEP_CONFIG'] = $configPath
        $variables['MOORKEEP_NO_PAUSE'] = '1'
        foreach ($key in $Environment.Keys) { $variables[$key] = $Environment[$key] }
        $cmd = Join-Path $env:SystemRoot 'System32\cmd.exe'
        Invoke-TestProcess -FilePath $cmd -Arguments "/d /s /c `"`"$installRoot\moorkeep.cmd`" $Arguments`"" -WorkingDirectory $sandbox.Project -InputLines $Keys -Environment $variables
    }

    function Get-Shortcut([string]$Path) { (New-Object -ComObject WScript.Shell).CreateShortcut($Path) }
}

AfterAll { Remove-TestDirectory $buildRoot }

Describe 'Release package' {
    It 'contains only the listed files, with forward-slash entries' {
        $archive = [System.IO.Compression.ZipFile]::OpenRead($zip)
        try { $names = @($archive.Entries | ForEach-Object { $_.FullName }) } finally { $archive.Dispose() }
        @($names | Where-Object { $_ -match '\\' }).Count | Should -Be 0
        @($names | Where-Object { $_ -match '(^|/)(tests|\.git|\.tools|\.github|out)/' }).Count | Should -Be 0
        $names | Should -Contain "moorkeep-$version/scripts/Install.ps1"
        $names | Should -Contain "moorkeep-$version/files.sha256"
    }
    It 'publishes the matching checksum' {
        $line = [System.IO.File]::ReadAllText((Join-Path $buildRoot 'SHA256SUMS.txt')).Trim()
        $line | Should -Be ("{0}  moorkeep-{1}.zip" -f (Get-FileHash -LiteralPath $zip).Hash.ToLowerInvariant(), $version)
    }
}

Describe 'Installation lifecycle' {
    BeforeEach {
        $sandbox = New-FakeSandbox
        $installRoot = Join-Path $sandbox.Root 'install (user)\Moorkeep'
        $configPath = Join-Path $sandbox.Root 'appdata\Moorkeep\config.json'
        $desktop = Join-Path $sandbox.Root 'Desktop'
        $startMenu = Join-Path $sandbox.Root 'StartMenu'
        $claudeProfile = Join-Path $sandbox.Root 'claude-profile'
        foreach ($folder in $desktop, $startMenu, $claudeProfile) { [void][System.IO.Directory]::CreateDirectory($folder) }
        Write-Utf8File -Path (Join-Path $claudeProfile 'settings.json') -Content '{"model":"synthetic"}'
    }
    AfterEach { Remove-TestDirectory $sandbox.Root }

    It 'installs a working shim and is idempotent' {
        Install-Here
        Install-Here

        (Invoke-Shim 'version').Output.Trim() | Should -Be $version
        @(Get-ChildItem -LiteralPath (Join-Path $installRoot 'versions')).Name | Should -Be $version
        Test-Path -LiteralPath $configPath | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $installRoot 'previous.txt') | Should -BeFalse
    }

    It 'previews with -WhatIf without writing anything' {
        Install-Here -Extra @{ WhatIf = $true; DesktopShortcut = $true; ProfileName = 'work' }
        Test-Path -LiteralPath $installRoot | Should -BeFalse
        Test-Path -LiteralPath $configPath | Should -BeFalse
        @(Get-ChildItem -LiteralPath $desktop).Count | Should -Be 0
    }

    It 'adds a profile without discarding existing settings, keeping a backup' {
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $configPath))
        Write-Utf8File -Path $configPath -Content '{"schemaVersion":1,"language":"en","profiles":{"keep":{}},"defaultProfile":"keep"}'

        Install-Here -Extra @{ ProfileName = 'work'; ConfigDirectory = $claudeProfile; IsolateAuthEnvironment = $true }

        $configuration = ConvertFrom-Json ([System.IO.File]::ReadAllText($configPath))
        $configuration.defaultProfile | Should -Be 'keep'
        @($configuration.profiles.PSObject.Properties.Name) -join ',' | Should -Be 'keep,work'
        $configuration.profiles.work.configDir | Should -Be $claudeProfile
        $configuration.profiles.work.removeEnvironment | Should -Contain 'ANTHROPIC_API_KEY'
        @(Get-ChildItem -LiteralPath (Split-Path -Parent $configPath) -Filter 'config.json.bak-*').Count | Should -Be 1
    }

    It 'never silently overwrites a different profile' {
        Install-Here -Extra @{ ProfileName = 'work'; ConfigDirectory = $claudeProfile }
        { Install-Here -Extra @{ ProfileName = 'work'; ConfigDirectory = 'C:\another' } } | Should -Throw '*already exists*'
    }

    It 'writes nothing when the existing configuration is invalid' {
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $configPath))
        Write-Utf8File -Path $configPath -Content '{ broken'
        { Install-Here } | Should -Throw
        Test-Path -LiteralPath $installRoot | Should -BeFalse
        [System.IO.File]::ReadAllText($configPath) | Should -Be '{ broken'
    }

    It 'runs claude from the installed menu with the profile and a clean policy environment' {
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $configPath))
        Copy-Item -LiteralPath $sandbox.Config -Destination $configPath
        Install-Here -Extra @{ ProfileName = 'work'; ConfigDirectory = $claudeProfile; SetDefaultProfile = $true }

        $run = Invoke-Shim '' -Keys 'n', 'x'

        $run.ExitCode | Should -Be 0 -Because $run.Output
        $call = Get-FakeCall $sandbox
        $call.env.CLAUDE_CONFIG_DIR | Should -Be $claudeProfile
        $call.env.PSExecutionPolicyPreference | Should -BeNullOrEmpty
        $call.env.MOORKEEP_SHIM | Should -BeNullOrEmpty
    }

    It 'gives claude back the execution policy preference the caller had' {
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $configPath))
        Copy-Item -LiteralPath $sandbox.Config -Destination $configPath
        Install-Here

        Invoke-Shim '' -Keys 'n', 'x' -Environment @{ PSExecutionPolicyPreference = 'AllSigned' } | Out-Null

        (Get-FakeCall $sandbox).env.PSExecutionPolicyPreference | Should -Be 'AllSigned'
    }

    It 'starts even with a foreign PSModulePath and hands it back unchanged' {
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $configPath))
        Copy-Item -LiteralPath $sandbox.Config -Destination $configPath
        Install-Here
        $foreign = Join-Path $sandbox.Root 'foreign modules'
        # A module that shadows a built-in one with something that cannot load.
        $shadow = Join-Path $foreign 'Microsoft.PowerShell.Utility'
        [void][System.IO.Directory]::CreateDirectory($shadow)
        Write-Utf8File -Path (Join-Path $shadow 'Microsoft.PowerShell.Utility.psd1') -Content "@{ ModuleVersion = '99.0'; PowerShellVersion = '99.0' }"

        (Invoke-Shim 'version' -Environment @{ PSModulePath = $foreign }).Output.Trim() | Should -Be $version
        Invoke-Shim '' -Keys 'n', 'x' -Environment @{ PSModulePath = $foreign } | Out-Null
        (Get-FakeCall $sandbox).env.PSModulePath | Should -Be $foreign
    }

    It 'upgrades, keeps one previous version and rolls back' {
        Install-Here
        $second = New-Package '0.9.0'
        $third = New-Package '0.10.0'

        Install-Here -Source $second
        Install-Here -Source $third
        (Invoke-Shim 'version').Output.Trim() | Should -Be '0.10.0'
        (@(Get-ChildItem -LiteralPath (Join-Path $installRoot 'versions')).Name | Sort-Object) -join ',' | Should -Be '0.10.0,0.9.0'

        & (Join-Path $installRoot 'versions\0.10.0\scripts\Rollback.ps1') -InstallRoot $installRoot 6>$null
        (Invoke-Shim 'version').Output.Trim() | Should -Be '0.9.0'
    }

    It 'keeps the active version when a new one fails its self-test' {
        Install-Here
        $broken = New-Package '0.9.1'
        Add-Content -LiteralPath (Join-Path $broken 'src\Moorkeep\Core\Config.ps1') -Value 'function {'

        { Install-Here -Source $broken } | Should -Throw

        (Invoke-Shim 'version').Output.Trim() | Should -Be $version
        @(Get-ChildItem -LiteralPath (Join-Path $installRoot 'versions')).Name | Should -Be $version
    }

    It 'refuses to roll back to a damaged version' {
        Install-Here
        Install-Here -Source (New-Package '0.9.0')
        Add-Content -LiteralPath (Join-Path $installRoot "versions\$version\moorkeep.ps1") -Value '# tampered'

        { & (Join-Path $installRoot 'versions\0.9.0\scripts\Rollback.ps1') -InstallRoot $installRoot 6>$null } | Should -Throw '*damaged*'
        (Invoke-Shim 'version').Output.Trim() | Should -Be '0.9.0'
    }

    It 'rejects a tampered package' {
        $tampered = New-Package '0.9.2'
        Add-PackageManifest $tampered
        Add-Content -LiteralPath (Join-Path $tampered 'src\moorkeep.ps1') -Value '# injected'
        { Install-Here -Source $tampered } | Should -Throw '*does not match*'
        Test-Path -LiteralPath $installRoot | Should -BeFalse
    }

    It 'updates only when the checksum matches' {
        Install-Here
        $next = New-Package '0.9.3'
        Add-PackageManifest $next
        $archive = New-Zip -Root $next -Name "moorkeep-0.9.3-$([Guid]::NewGuid().ToString('N').Substring(0,6)).zip"
        $updater = Join-Path $installRoot "versions\$version\scripts\Update.ps1"
        $bad = "$($archive.Sums).bad"
        Write-Utf8File -Path $bad -Content (('0' * 64) + "  $(Split-Path -Leaf $archive.Zip)`n")

        { & $updater -PackagePath $archive.Zip -ChecksumPath $bad -InstallRoot $installRoot } | Should -Throw '*Checksum mismatch*'
        (Invoke-Shim 'version').Output.Trim() | Should -Be $version

        & $updater -PackagePath $archive.Zip -ChecksumPath $archive.Sums -InstallRoot $installRoot 6>$null
        (Invoke-Shim 'version').Output.Trim() | Should -Be '0.9.3'
    }

    It 'does not replace a foreign shortcut without permission, and restores it afterwards' {
        $link = Join-Path $desktop 'My Launcher.lnk'
        $original = Get-Shortcut $link
        $original.TargetPath = "$env:SystemRoot\System32\notepad.exe"
        $original.Arguments = 'original'
        $original.Save()
        $extra = @{ DesktopShortcut = $true; ShortcutName = 'My Launcher' }

        { Install-Here -Extra $extra } | Should -Throw '*already exists*'
        Test-Path -LiteralPath $installRoot | Should -BeFalse

        $extra['ReplaceShortcut'] = $true
        Install-Here -Extra $extra
        Install-Here -Extra $extra
        (Get-Shortcut $link).TargetPath | Should -Be (Join-Path $installRoot 'moorkeep.cmd')
        @(Get-ChildItem -LiteralPath (Join-Path $installRoot 'backups')).Count | Should -Be 1

        & (Join-Path $installRoot "versions\$version\scripts\Rollback.ps1") -InstallRoot $installRoot -RestoreShortcuts 6>$null
        (Get-Shortcut $link).Arguments | Should -Be 'original'
    }

    It 'uninstalls only its own files' {
        Install-Here -Extra @{ ProfileName = 'work'; ConfigDirectory = $claudeProfile; DesktopShortcut = $true; StartMenuShortcut = $true }
        $stranger = Join-Path $installRoot 'keep-me.txt'
        Set-Content -LiteralPath $stranger -Value 'mine'
        $other = Join-Path $desktop 'Other.lnk'
        $shortcut = Get-Shortcut $other
        $shortcut.TargetPath = "$env:SystemRoot\System32\notepad.exe"
        $shortcut.Save()

        & (Join-Path $installRoot "versions\$version\scripts\Uninstall.ps1") -InstallRoot $installRoot -ConfigPath $configPath -StateDirectory $sandbox.State 6>$null

        Test-Path -LiteralPath (Join-Path $installRoot 'versions') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $installRoot 'moorkeep.cmd') | Should -BeFalse
        Test-Path -LiteralPath $stranger | Should -BeTrue
        @(Get-ChildItem -LiteralPath $desktop).Name | Should -Be 'Other.lnk'
        @(Get-ChildItem -LiteralPath $startMenu).Count | Should -Be 0
        Test-Path -LiteralPath $configPath | Should -BeTrue
        [System.IO.File]::ReadAllText((Join-Path $claudeProfile 'settings.json')) | Should -Be '{"model":"synthetic"}'
    }

    It 'removes launcher preferences only when asked' {
        Install-Here -Extra @{ ProfileName = 'work'; ConfigDirectory = $claudeProfile }
        & (Join-Path $package 'scripts\Uninstall.ps1') -InstallRoot $installRoot -ConfigPath $configPath -StateDirectory $sandbox.State -RemoveUserData 6>$null
        Test-Path -LiteralPath $configPath | Should -BeFalse
        Test-Path -LiteralPath $installRoot | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $claudeProfile 'settings.json') | Should -BeTrue
    }

    It 'never follows a junction while deleting' {
        Install-Here
        $precious = Join-Path $sandbox.Root 'precious'
        [void][System.IO.Directory]::CreateDirectory($precious)
        Set-Content -LiteralPath (Join-Path $precious 'data.txt') -Value 'keep'
        $junction = Join-Path $installRoot "versions\$version\link"
        New-Item -ItemType Junction -Path $junction -Target $precious | Out-Null
        try {
            { & (Join-Path $package 'scripts\Uninstall.ps1') -InstallRoot $installRoot -ConfigPath $configPath -StateDirectory $sandbox.State 6>$null } | Should -Throw '*junction*'
            Test-Path -LiteralPath (Join-Path $precious 'data.txt') | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $installRoot 'moorkeep.cmd') | Should -BeTrue
        }
        finally { [System.IO.Directory]::Delete($junction) }
    }

    It 'refuses <label> as an install folder' -ForEach @(
        @{ label = 'the user profile'; target = { $env:USERPROFILE } }
        @{ label = 'a Claude configuration folder'; target = { Join-Path $env:USERPROFILE '.claude' } }
        @{ label = 'a non-empty folder it did not create'; target = { $sandbox.Root } }
    ) {
        $installRoot = & $target
        { Install-Here } | Should -Throw
    }

    It 'refuses to uninstall a folder without the marker' {
        { & (Join-Path $package 'scripts\Uninstall.ps1') -InstallRoot $sandbox.Project } | Should -Throw '*marker*'
    }

    It 'shows a clear error when the installation is incomplete' {
        Install-Here
        Remove-Item -LiteralPath (Join-Path $installRoot 'current.txt')
        $run = Invoke-Shim 'version'
        $run.ExitCode | Should -Be 72
        $run.Output | Should -Match 'incomplete'
    }
}
