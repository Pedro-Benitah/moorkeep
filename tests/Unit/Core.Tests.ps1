BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'TestHelpers.psm1') -Force
    Get-Module -Name Moorkeep | Remove-Module -Force
    Import-Module (Join-Path (Get-RepositoryRoot) 'src\Moorkeep\Moorkeep.psd1') -Force
}

Describe 'Native argument quoting' {
    It 'round-trips <label> through a real process' -ForEach @(
        @{ label = 'an empty argument'; value = '' }
        @{ label = 'spaces'; value = 'a b' }
        @{ label = 'embedded quotes'; value = 'say "hi"' }
        @{ label = 'a trailing backslash with a space'; value = 'C:\dir with space\' }
        @{ label = 'backslashes before a quote'; value = 'a\\"b' }
        @{ label = 'shell metacharacters'; value = 'x&y|z>w<v^%PATH%!;' }
        @{ label = 'a tab and a line break'; value = "one`ttwo`nthree" }
    ) {
        $fake = Get-FakeProgram
        $folder = New-TestDirectory -Label 'quote'
        try {
            InModuleScope Moorkeep -Parameters @{ fake = $fake; value = $value; folder = $folder } {
                param($fake, $value, $folder)
                $startInfo = New-ProcessStartDefinition -FilePath $fake -ArgumentList @('first', $value, 'last') -WorkingDirectory $folder
                Invoke-CapturedProcess -StartInfo $startInfo -Environment @{ MOORKEEP_FAKE_DIR = $folder } | Out-Null
            }
            $call = ConvertFrom-Json ([System.IO.File]::ReadAllLines((Join-Path $folder 'calls.jsonl'))[0])
            @($call.args).Count | Should -Be 3
            @($call.args)[1] | Should -BeExactly $value
        }
        finally { Remove-TestDirectory $folder }
    }

    It 'refuses <label> for batch files' -ForEach @(
        @{ label = 'a quote'; value = 'a"b' }, @{ label = 'an ampersand'; value = 'a&b' },
        @{ label = 'percent'; value = '%TEMP%' }, @{ label = 'a pipe'; value = 'a|b' },
        @{ label = 'a caret'; value = 'a^b' }, @{ label = 'a bang'; value = '!x!' },
        @{ label = 'a line break'; value = "a`nb" }
    ) {
        InModuleScope Moorkeep -Parameters @{ value = $value } {
            param($value)
            { ConvertTo-BatchCommandLine -BatchPath 'C:\tools\claude.cmd' -ArgumentList $value } | Should -Throw '*Refusing*'
        }
    }
}

Describe 'Scoped environment' {
    It 'restores previous values, including after an error' {
        InModuleScope Moorkeep {
            $env:MOORKEEP_TEST_KEEP = 'original'
            $env:MOORKEEP_TEST_NEW = $null
            try {
                { Invoke-WithEnvironment -Changes @{ MOORKEEP_TEST_KEEP = $null; MOORKEEP_TEST_NEW = 'x' } -ScriptBlock {
                        Test-Path Env:MOORKEEP_TEST_KEEP | Should -BeFalse
                        $env:MOORKEEP_TEST_NEW | Should -Be 'x'
                        throw 'boom'
                    } } | Should -Throw 'boom'
                $env:MOORKEEP_TEST_KEEP | Should -Be 'original'
                Test-Path Env:MOORKEEP_TEST_NEW | Should -BeFalse
            }
            finally { Remove-Item Env:MOORKEEP_TEST_KEEP -ErrorAction SilentlyContinue }
        }
    }
}

Describe 'Program resolution' {
    BeforeAll {
        $root = New-TestDirectory -Label 'path'
        foreach ($name in 'cwd', 'relative', 'first', 'second', 'home\.local\bin') {
            [void][System.IO.Directory]::CreateDirectory((Join-Path $root $name))
        }
        foreach ($file in 'cwd\claude.cmd', 'relative\claude.exe', 'second\claude.exe', 'first\claude.cmd', 'home\.local\bin\claude.exe') {
            Set-Content -LiteralPath (Join-Path $root $file) -Value 'x'
        }
    }
    AfterAll { Remove-TestDirectory $root }

    It 'ignores the current directory and relative PATH entries' {
        Push-Location -LiteralPath (Join-Path $root 'cwd')
        try {
            InModuleScope Moorkeep -Parameters @{ root = $root } {
                param($root)
                Find-ClaudeExecutable -PathValue ".;..\relative;relative;" -HomeDirectory (Join-Path $root 'nobody') | Should -BeNullOrEmpty
            }
        }
        finally { Pop-Location }
    }

    It 'honours PATH order across file types' {
        InModuleScope Moorkeep -Parameters @{ root = $root } {
            param($root)
            Find-ClaudeExecutable -PathValue "$root\first;$root\second" -HomeDirectory $root | Should -Be "$root\first\claude.cmd"
        }
    }

    It 'falls back to the native install location' {
        InModuleScope Moorkeep -Parameters @{ root = $root } {
            param($root)
            Find-ClaudeExecutable -PathValue '' -HomeDirectory "$root\home" | Should -Be "$root\home\.local\bin\claude.exe"
        }
    }

    It 'never replaces a configured path with another binary' {
        InModuleScope Moorkeep -Parameters @{ root = $root } {
            param($root)
            Find-ClaudeExecutable -ConfiguredPath "$root\gone.exe" -PathValue "$root\second" -HomeDirectory "$root\home" | Should -BeNullOrEmpty
        }
    }
}

Describe 'Display sanitization' {
    It 'removes control and format characters' {
        InModuleScope Moorkeep {
            $hostile = "a$([char]27)[31mb$([char]7)c`r`nd$([char]0x202E)e$([char]0x9B)f"
            $clean = ConvertTo-DisplayText $hostile
            $clean | Should -Not -Match '[\p{Cc}\p{Cf}]'
            $clean | Should -Match '^a .31mb c  d e f$'
        }
    }
    It 'truncates long text' {
        InModuleScope Moorkeep { (ConvertTo-DisplayText ('x' * 50) -MaxLength 10) | Should -Be 'xxxxxxx...' }
    }
}

Describe 'Session list parsing' {
    It 'returns $null for <label>' -ForEach @(
        @{ label = 'empty output'; text = '' }, @{ label = 'plain text'; text = '3 agents' },
        @{ label = 'an object'; text = '{"id":"a"}' }, @{ label = 'broken JSON'; text = '[{"id":]' }
    ) {
        InModuleScope Moorkeep -Parameters @{ text = $text } {
            param($text)
            ($null -eq (ConvertFrom-SessionJson -Text $text)) | Should -BeTrue
        }
    }
    It 'accepts an empty list' {
        InModuleScope Moorkeep {
            $result = ConvertFrom-SessionJson -Text '[]'
            ($null -eq $result) | Should -BeFalse
            @($result).Count | Should -Be 0
        }
    }
    It 'tolerates missing and unknown fields and blanks unsafe ids' {
        InModuleScope Moorkeep {
            $parsed = ConvertFrom-SessionJson -Text '[{"id":"ok_1-a","status":"busy","extra":{"x":1}},{"id":"--help"},{"id":"a b"},5]'
            $result = @($parsed)
            $result.Count | Should -Be 3
            $result[0].Id | Should -Be 'ok_1-a'
            $result[0].State | Should -Be 'busy'
            $result[0].StartedAt | Should -Be 0
            $result[1].Id | Should -Be ''
            $result[2].Id | Should -Be ''
        }
    }
    It 'reports a timeout instead of hanging' {
        $sandbox = New-FakeSandbox -Scenario @{ list = 'hang' }
        try {
            InModuleScope Moorkeep -Parameters @{ sandbox = $sandbox } {
                param($sandbox)
                $watch = [Diagnostics.Stopwatch]::StartNew()
                $result = Get-ClaudeSessions -ClaudePath $sandbox.Claude -Environment @{ MOORKEEP_FAKE_DIR = $sandbox.Fake } -TimeoutMilliseconds 1500
                $watch.Elapsed.TotalSeconds | Should -BeLessThan 12
                $result.Available | Should -BeFalse
                $result.Reason | Should -Be 'timeout'
            }
        }
        finally { Remove-TestDirectory $sandbox.Root }
    }
}

Describe 'Background move detection' {
    It 'selects only new background sessions of the same folder' {
        InModuleScope Moorkeep {
            function new($id, $kind, $dir) { [pscustomobject]@{ Id = $id; Kind = $kind; Directory = $dir; StartedAt = 0 } }
            $before = @(new 'a' 'background' 'C:\p')
            $after = @((new 'a' 'background' 'C:\p'), (new 'b' 'background' 'c:\P\'), (new 'c' 'interactive' 'C:\p'), (new 'd' 'background' 'C:\other'), (new '' 'background' 'C:\p'))
            @(Select-NewBackgroundSession -Before $before -After $after -Directory 'C:\p' | ForEach-Object { $_.Id }) -join ',' | Should -Be 'b'
        }
    }
    It 'treats an age of <age> ms as recent = <expected>' -ForEach @(
        @{ age = 0; expected = $true }, @{ age = 15000; expected = $true }, @{ age = 15001; expected = $false },
        @{ age = -1500; expected = $true }, @{ age = -60000; expected = $false }
    ) {
        InModuleScope Moorkeep -Parameters @{ age = $age; expected = $expected } {
            param($age, $expected)
            Test-RecentBackgroundMove -Session ([pscustomobject]@{ StartedAt = 1000000 }) -NowMilliseconds (1000000 + $age) | Should -Be $expected
        }
    }
    It 'is not recent when startedAt is unknown' {
        InModuleScope Moorkeep {
            Test-RecentBackgroundMove -Session ([pscustomobject]@{ StartedAt = 0 }) -NowMilliseconds 5 | Should -BeFalse
        }
    }
}

Describe 'Configuration' {
    BeforeEach {
        $folder = New-TestDirectory -Label 'config'
        $file = Join-Path $folder 'config.json'
    }
    AfterEach { Remove-TestDirectory $folder }

    It 'uses safe defaults when there is no file' {
        InModuleScope Moorkeep -Parameters @{ file = $file } {
            param($file)
            $configuration = Read-MoorkeepConfiguration -Path $file
            $configuration.DefaultProfile | Should -Be 'default'
            $configuration.Profiles['default'].Mode | Should -Be 'inherit'
            $configuration.Profiles['default'].RemoveEnvironment.Count | Should -Be 0
        }
    }

    It 'rejects <label>' -ForEach @(
        @{ label = 'broken JSON'; json = '{' }
        @{ label = 'an array at the top'; json = '[1]' }
        @{ label = 'a future schema'; json = '{"schemaVersion":2}' }
        @{ label = 'a missing schema'; json = '{}' }
        @{ label = 'an unknown setting'; json = '{"schemaVersion":1,"autoSwitch":true}' }
        @{ label = 'an unknown profile setting'; json = '{"schemaVersion":1,"profiles":{"a":{"token":"x"}}}' }
        @{ label = 'a hostile profile name'; json = '{"schemaVersion":1,"profiles":{"a\" & calc":{}}}' }
        @{ label = 'a relative configDir'; json = '{"schemaVersion":1,"profiles":{"a":{"configDir":"..\\x"}}}' }
        @{ label = 'an unresolved variable'; json = '{"schemaVersion":1,"profiles":{"a":{"configDir":"%NO_SUCH_VARIABLE_MK%\\x"}}}' }
        @{ label = 'removing PATH'; json = '{"schemaVersion":1,"profiles":{"a":{"removeEnvironment":["PATH"]}}}' }
        @{ label = 'removing CLAUDE_CONFIG_DIR'; json = '{"schemaVersion":1,"profiles":{"a":{"removeEnvironment":["CLAUDE_CONFIG_DIR"]}}}' }
        @{ label = 'an undefined default profile'; json = '{"schemaVersion":1,"defaultProfile":"z","profiles":{"a":{}}}' }
        @{ label = 'no profiles'; json = '{"schemaVersion":1,"profiles":{}}' }
        @{ label = 'a claudePath that is not a program'; json = '{"schemaVersion":1,"claudePath":"C:\\x\\a.ps1"}' }
        @{ label = 'a relative claudePath'; json = '{"schemaVersion":1,"claudePath":"claude.exe"}' }
        @{ label = 'a non-boolean flag'; json = '{"schemaVersion":1,"openAgentViewAfterBackground":"yes"}' }
        @{ label = 'an unknown language'; json = '{"schemaVersion":1,"language":"xx"}' }
    ) {
        Write-Utf8File -Path $file -Content $json
        InModuleScope Moorkeep -Parameters @{ file = $file } {
            param($file)
            { Read-MoorkeepConfiguration -Path $file } | Should -Throw
        }
    }

    It 'expands ~ and variables in configDir' {
        Write-Utf8File -Path $file -Content '{"schemaVersion":1,"profiles":{"a":{"configDir":"~\\.claude-a\\"},"b":{"configDir":"%SystemRoot%\\b"}}}'
        InModuleScope Moorkeep -Parameters @{ file = $file } {
            param($file)
            $configuration = Read-MoorkeepConfiguration -Path $file
            $configuration.Profiles['a'].Directory | Should -Be "$env:USERPROFILE\.claude-a"
            $configuration.Profiles['b'].Directory | Should -Be "$env:SystemRoot\b"
            $configuration.DefaultProfile | Should -Be 'a'
        }
    }

    It 'returns the caller execution policy to children started through the shim' {
        InModuleScope Moorkeep {
            $profileDefinition = [pscustomobject]@{ Mode = 'inherit'; Directory = $null; RemoveEnvironment = @() }
            try {
                $env:MOORKEEP_SHIM = '1'
                $env:MOORKEEP_PREVIOUS_PSEP = $null
                $changes = Get-ProfileEnvironment -ProfileDefinition $profileDefinition
                $changes.ContainsKey('PSExecutionPolicyPreference') | Should -BeTrue
                $changes['PSExecutionPolicyPreference'] | Should -BeNullOrEmpty
                $env:MOORKEEP_PREVIOUS_PSEP = 'AllSigned'
                (Get-ProfileEnvironment -ProfileDefinition $profileDefinition)['PSExecutionPolicyPreference'] | Should -Be 'AllSigned'
                $env:MOORKEEP_SHIM = $null
                (Get-ProfileEnvironment -ProfileDefinition $profileDefinition).Count | Should -Be 0
            }
            finally {
                $env:MOORKEEP_SHIM = $null
                $env:MOORKEEP_PREVIOUS_PSEP = $null
            }
        }
    }
}

Describe 'Workspaces' {
    BeforeAll {
        $root = New-TestDirectory -Label 'workspace'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $root 'a b [1]\child'))
        [void][System.IO.Directory]::CreateDirectory((Join-Path $root '%TEMP%'))
    }
    AfterAll { Remove-TestDirectory $root }

    It 'resolves <label>' -ForEach @(
        @{ label = 'a quoted path'; text = '"{0}\a b [1]"'; expected = '{0}\a b [1]' }
        @{ label = 'a PowerShell drag and drop'; text = "& '{0}\a b [1]'"; expected = '{0}\a b [1]' }
        @{ label = 'a relative path'; text = 'a b [1]\child'; expected = '{0}\a b [1]\child' }
        @{ label = 'a literal percent folder before expanding it'; text = '{0}\%TEMP%'; expected = '{0}\%TEMP%' }
        @{ label = 'a trailing separator'; text = '{0}\a b [1]\'; expected = '{0}\a b [1]' }
    ) {
        InModuleScope Moorkeep -Parameters @{ root = $root; text = ($text -f $root); expected = ($expected -f $root) } {
            param($root, $text, $expected)
            $result = Resolve-WorkspaceDirectory -InputText $text -BaseDirectory $root
            $result.Success | Should -BeTrue
            $result.Path | Should -Be $expected
        }
    }

    It 'rejects <label>' -ForEach @(
        @{ label = 'a missing folder'; text = 'nope' }, @{ label = 'a drive-relative path'; text = 'C:windows' },
        @{ label = 'a registry path'; text = 'HKLM:\SOFTWARE' }, @{ label = 'a provider path'; text = 'Registry::HKEY_LOCAL_MACHINE' },
        @{ label = 'invalid characters'; text = 'a<>|b' }, @{ label = 'blank input'; text = '   ' }
    ) {
        InModuleScope Moorkeep -Parameters @{ root = $root; text = $text } {
            param($root, $text)
            (Resolve-WorkspaceDirectory -InputText $text -BaseDirectory $root).Success | Should -BeFalse
        }
    }

    It 'keeps up to nine recent folders per profile, newest first, without duplicates' {
        InModuleScope Moorkeep -Parameters @{ root = $root } {
            param($root)
            $stateFile = Join-Path $root 'state\state.json'
            foreach ($number in 1..12) {
                $directory = Join-Path $root "r$number"
                [void][System.IO.Directory]::CreateDirectory($directory)
                Add-RecentDirectory -StateFile $stateFile -ProfileName 'one' -Directory $directory
            }
            Add-RecentDirectory -StateFile $stateFile -ProfileName 'one' -Directory (Join-Path $root 'R5')
            Add-RecentDirectory -StateFile $stateFile -ProfileName 'two' -Directory $root
            $recent = @(Get-RecentDirectory -StateFile $stateFile -ProfileName 'one')
            $recent.Count | Should -Be 9
            $recent[0] | Should -Be (Join-Path $root 'R5')
            @($recent | Where-Object { $_ -like '*\r5' }).Count | Should -Be 1
            @(Get-RecentDirectory -StateFile $stateFile -ProfileName 'two').Count | Should -Be 1
            @(Get-ChildItem -LiteralPath (Join-Path $root 'state')).Name -join ',' | Should -Be 'state.json'
        }
    }

    It 'chooses the initial folder: <label>' -ForEach @(
        @{ label = 'explicit wins'; requested = 'C:\req'; current = 'C:\home'; here = $false; expected = 'C:\req' }
        @{ label = 'a project folder is kept'; requested = $null; current = 'C:\proj'; here = $false; expected = 'C:\proj' }
        @{ label = 'a neutral folder uses the last one'; requested = $null; current = 'C:\home\'; here = $false; expected = 'C:\last' }
        @{ label = '--here keeps even a neutral folder'; requested = $null; current = 'C:\home'; here = $true; expected = 'C:\home' }
    ) {
        InModuleScope Moorkeep -Parameters @{ requested = $requested; current = $current; here = $here; expected = $expected } {
            param($requested, $current, $here, $expected)
            Get-InitialDirectory -Requested $requested -UseCurrent:$here -CurrentDirectory $current -NeutralDirectories 'C:\home' -Recent 'C:\last' -HomeDirectory 'C:\home' | Should -Be $expected
        }
    }
}

Describe 'New session windows' {
    It 'builds a Windows Terminal tab command with escaped separators' {
        InModuleScope Moorkeep {
            $launch = Get-NewSessionLaunch -TerminalPath 'C:\wt\wt.exe' -PowerShellPath 'C:\ps\powershell.exe' -EntryScript 'C:\app;x\moorkeep.ps1' -Directory 'C:\' -ProfileName 'work'
            $launch.Kind | Should -Be 'tab'
            $launch.Arguments | Should -BeLike '-w 0 new-tab -d C:\ C:\ps\powershell.exe*'
            $launch.Arguments | Should -BeLike '*C:\app\;x\moorkeep.ps1 --profile work --spawned'
            ($launch.Arguments -replace '\\;', '') | Should -Not -Match ';'
        }
    }
    It 'escapes a folder name that tries to add a second command' {
        InModuleScope Moorkeep {
            $launch = Get-NewSessionLaunch -TerminalPath 'wt.exe' -PowerShellPath 'p.exe' -EntryScript 'm.ps1' -Directory 'C:\x ; calc' -ProfileName 'a'
            $launch.Arguments | Should -BeLike '*-d "C:\x \; calc" p.exe*'
        }
    }
    It 'falls back to a new window without Windows Terminal' {
        InModuleScope Moorkeep {
            $launch = Get-NewSessionLaunch -TerminalPath $null -PowerShellPath 'p.exe' -EntryScript 'C:\a b\m.ps1' -Directory 'C:\d' -ConfigDirectory 'C:\c d\'
            $launch.Kind | Should -Be 'window'
            $launch.FilePath | Should -Be 'p.exe'
            $launch.WorkingDirectory | Should -Be 'C:\d'
            $launch.Arguments | Should -BeLike '*-File "C:\a b\m.ps1" --config-dir "C:\c d\\" --spawned'
        }
    }
}

Describe 'Command line parsing' {
    It 'keeps everything after exec for claude' {
        InModuleScope Moorkeep {
            $options = ConvertFrom-LauncherArgument -ArgumentList '--profile', 'work', 'exec', '--profile', 'x', 'help'
            $options.Command | Should -Be 'exec'
            $options.ProfileName | Should -Be 'work'
            $options.PassThrough -join ' ' | Should -Be '--profile x help'
        }
    }
    It 'rejects <label>' -ForEach @(
        @{ label = 'a missing profile name'; list = @('--profile') }
        @{ label = 'both profile selectors'; list = @('--profile', 'a', '--config-dir', 'C:\a') }
        @{ label = 'two folders'; list = @('a', 'b') }
        @{ label = 'an unknown option'; list = @('--dangerously-skip-permissions') }
    ) {
        InModuleScope Moorkeep -Parameters @{ list = $list } {
            param($list)
            { ConvertFrom-LauncherArgument -ArgumentList $list } | Should -Throw
        }
    }
}

Describe 'Argument source' {
    It 'reads the raw command line when started with -File on the same script' {
        InModuleScope Moorkeep {
            $saved = $env:MOORKEEP_SHIM
            try {
                $env:MOORKEEP_SHIM = '1'
                $result = Resolve-MoorkeepArgument -ScriptPath 'C:\a\m.ps1' -Fallback 'x' -CallDepth 1 -CommandLine 'ps', '-NoProfile', '-File', 'C:\a\m.ps1', 'exec', '-d:f'
                $result -join '|' | Should -Be 'exec|-d:f'
            }
            finally { $env:MOORKEEP_SHIM = $saved }
        }
    }
    It 'uses $args when <label>' -ForEach @(
        @{ label = 'called from another script'; depth = 2; line = @('ps', '-File', 'C:\a\m.ps1', 'raw') }
        @{ label = 'the -File script is a different one'; depth = 1; line = @('ps', '-File', 'C:\a\other.ps1', 'raw') }
        @{ label = 'there is no -File'; depth = 1; line = @('ps', '-Command', 'x') }
    ) {
        InModuleScope Moorkeep -Parameters @{ depth = $depth; line = $line } {
            param($depth, $line)
            Resolve-MoorkeepArgument -ScriptPath 'C:\a\m.ps1' -Fallback 'kept' -CallDepth $depth -CommandLine $line | Should -Be 'kept'
        }
    }
}

Describe 'Strict validation and child environments' {
    It 'rejects values that only end in a line break' {
        InModuleScope Moorkeep {
            { ConvertTo-ProfileDefinition -Name "work`n" -Data ([pscustomobject]@{}) } | Should -Throw
            { ConvertTo-ProfileDefinition -Name 'w' -Data ([pscustomobject]@{ removeEnvironment = @("CLAUDE_X`n") }) } | Should -Throw
            (ConvertFrom-SessionJson -Text '[{"id":"abcd\n"}]')[0].Id | Should -Be ''
        }
    }
    It 'gives the original PSModulePath to claude but not to PowerShell children' {
        InModuleScope Moorkeep {
            $definition = [pscustomobject]@{ Mode = 'inherit'; Directory = $null; RemoveEnvironment = @() }
            $saved = @($env:MOORKEEP_SHIM, $env:MOORKEEP_PREVIOUS_PSMODULEPATH)
            try {
                $env:MOORKEEP_SHIM = '1'
                $env:MOORKEEP_PREVIOUS_PSMODULEPATH = 'C:\original'
                (Get-ProfileEnvironment -ProfileDefinition $definition)['PSModulePath'] | Should -Be 'C:\original'
                (Get-ProfileEnvironment -ProfileDefinition $definition -ForPowerShellChild).ContainsKey('PSModulePath') | Should -BeFalse
            }
            finally { $env:MOORKEEP_SHIM = $saved[0]; $env:MOORKEEP_PREVIOUS_PSMODULEPATH = $saved[1] }
        }
    }
}

Describe 'Menu input' {
    It 'reads end of input as exit' {
        InModuleScope Moorkeep {
            Mock Test-InputRedirected { $true }
            Mock Read-RedirectedLine { return $null }
            Read-MenuKey | Should -Be 'X'
        }
    }
    It 'ignores a byte order mark before redirected input' {
        InModuleScope Moorkeep {
            Mock Test-InputRedirected { $true }
            Mock Read-StandardInputLine { return "$([char]0xFEFF)n" }
            Read-MenuKey | Should -Be 'N'
        }
    }
    It 'rejects out-of-range list choices' {
        InModuleScope Moorkeep {
            Select-ListEntry -Answer ' 2 ' -Count 3 | Should -Be 1
            foreach ($bad in '0', '4', '-1', 'a', '', $null) { Select-ListEntry -Answer $bad -Count 3 | Should -Be -1 }
        }
    }
}
