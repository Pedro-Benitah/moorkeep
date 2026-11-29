# The real entry script, driven through redirected input, against the claude double.

BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'TestHelpers.psm1') -Force
}

Describe 'Background sessions (the original defect)' {
    BeforeEach {
        $sandbox = New-FakeSandbox
        Set-FakeSessions -Sandbox $sandbox -Json '[]'
    }
    AfterEach { Remove-TestDirectory $sandbox.Root }

    It 'returns to the menu and opens the agent view once after /bg' {
        Set-FakeSessions -Sandbox $sandbox -AfterRun -Json '[{"id":"bbbb2222","kind":"background","cwd":"__CWD__","name":"moved","state":"blocked","startedAt":__NOW__}]'

        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'n', 'x'

        $run.ExitCode | Should -Be 0
        $calls = @(Get-FakeCall $sandbox)
        $calls.Count | Should -Be 2
        @($calls[0].args).Count | Should -Be 0
        @($calls[1].args) -join ' ' | Should -Be 'agents'
        $run.Output | Should -Match 'Session moved to the background: bbbb2222'
        $run.Output | Should -Match 'FAKE AGENT VIEW'
        $run.Output | Should -Match 'Bye\.'
    }

    It 'only prints a notice when the move is old (left-arrow path, user already saw the agent view)' {
        Set-FakeSessions -Sandbox $sandbox -AfterRun -Json '[{"id":"cccc3333","kind":"background","cwd":"__CWD__","name":"moved","startedAt":__OLD__}]'

        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'c', 'x'

        @(Get-FakeCall $sandbox).Count | Should -Be 1
        @((Get-FakeCall $sandbox).args) -join ' ' | Should -Be '--continue'
        $run.Output | Should -Match 'Press \[Enter\] for the agent view'
    }

    It 'does not open the agent view after a normal exit' {
        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'n', 'x'

        @(Get-FakeCall $sandbox).Count | Should -Be 1
        $run.Output | Should -Not -Match 'moved to the background'
    }

    It 'ignores a new background session that belongs to another folder' {
        Set-FakeSessions -Sandbox $sandbox -AfterRun -Json '[{"id":"dddd4444","kind":"background","cwd":"C:\\somewhere-else","name":"other tab","startedAt":__NOW__}]'

        Invoke-Launcher -Sandbox $sandbox -Keys 'n', 'x' | Out-Null

        @(Get-FakeCall $sandbox).Count | Should -Be 1
    }

    It 'respects openAgentViewAfterBackground = false' {
        Set-FakeConfiguration -Sandbox $sandbox -Settings @{ openAgentViewAfterBackground = $false }
        Set-FakeSessions -Sandbox $sandbox -AfterRun -Json '[{"id":"eeee5555","kind":"background","cwd":"__CWD__","startedAt":__NOW__}]'

        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'n', 'x'

        @(Get-FakeCall $sandbox).Count | Should -Be 1
        $run.Output | Should -Match 'moved to the background: eeee5555'
    }

    It 'never opens the agent view when claude failed' {
        Set-FakeScenario -Sandbox $sandbox -Scenario @{ interactiveExit = 3 }
        Set-FakeSessions -Sandbox $sandbox -AfterRun -Json '[{"id":"ffff6666","kind":"background","cwd":"__CWD__","startedAt":__NOW__}]'

        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'n', 'x'

        @(Get-FakeCall $sandbox).Count | Should -Be 1
        $run.Output | Should -Match 'claude exited with code 3'
        $run.ExitCode | Should -Be 0
    }
}

Describe 'Menu actions' {
    BeforeEach { $sandbox = New-FakeSandbox }
    AfterEach { Remove-TestDirectory $sandbox.Root }

    It 'opens the native agent view with Enter, in the working folder' {
        $run = Invoke-Launcher -Sandbox $sandbox -Keys '', 'x'

        $calls = @(Get-FakeCall $sandbox)
        @($calls[0].args) -join ' ' | Should -Be 'agents'
        $calls[0].cwd | Should -Be $sandbox.Project
        $run.ExitCode | Should -Be 0
    }

    It 'resumes through the native picker' {
        Invoke-Launcher -Sandbox $sandbox -Keys 'r', 'x' | Out-Null
        @((Get-FakeCall $sandbox).args) -join ' ' | Should -Be '--resume'
    }

    It 'ends when input closes instead of looping' {
        $run = Invoke-Launcher -Sandbox $sandbox -Keys @()
        $run.ExitCode | Should -Be 0
        @(Get-FakeCall $sandbox).Count | Should -Be 0
    }

    It 'keeps running after an unknown option' {
        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'z', '?', 'x'
        $run.Output | Should -Match 'unknown option'
        $run.Output | Should -Match 'Quick help'
        $run.ExitCode | Should -Be 0
    }

    It 'keeps the menu when claude cannot be found' {
        Set-FakeConfiguration -Sandbox $sandbox -Settings @{ claudePath = (Join-Path $sandbox.Root 'missing\claude.exe') }

        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'n', '', 'x'

        $run.Output | Should -Match 'Could not find the claude executable'
        $run.Output | Should -Match 'Bye\.'
        $run.ExitCode | Should -Be 0
    }

    It 'degrades gracefully when session listing is <mode>' -ForEach @(
        @{ mode = 'unsupported' }, @{ mode = 'garbage' }) {
        Set-FakeScenario -Sandbox $sandbox -Scenario @{ list = $mode }

        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'n', 'a', 'x'

        $run.Output | Should -Match 'Session list unavailable'
        @(Get-FakeCall $sandbox).Count | Should -Be 1
        $run.ExitCode | Should -Be 0
    }

    It 'falls back to agents --json when --all is not supported' {
        Set-FakeScenario -Sandbox $sandbox -Scenario @{ list = 'no-all' }
        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'x'
        $run.Output | Should -Match 'Active sessions: 0 in background'
    }

    It 'attaches to the chosen background session and never offers an unsafe id' {
        Set-FakeSessions -Sandbox $sandbox -Json ('[{"id":"x & calc","kind":"background","cwd":"C:\\p","name":"hostile"},' +
            '{"id":"abcd1234","kind":"background","cwd":"C:\\p","name":"good","state":"stopped"},' +
            '{"id":"inter001","kind":"interactive","cwd":"C:\\p","name":"window"}]')

        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'a', '1', 'x'

        @((Get-FakeCall $sandbox).args) -join ' ' | Should -Be 'attach abcd1234'
        $run.Output | Should -Not -Match '\[2\] '
    }

    It 'does nothing when attach is cancelled' {
        Set-FakeSessions -Sandbox $sandbox -Json '[{"id":"abcd1234","kind":"background","cwd":"C:\\p"}]'
        Invoke-Launcher -Sandbox $sandbox -Keys 'a', '', 'x' | Out-Null
        @(Get-FakeCall $sandbox).Count | Should -Be 0
    }

    It 'strips terminal escape sequences from session names' {
        $escape = '\u001b'
        Set-FakeSessions -Sandbox $sandbox -Json "[{`"id`":`"abcd1234`",`"kind`":`"background`",`"pid`":5,`"cwd`":`"C:\\p`",`"name`":`"evil$escape[2J$escape]0;owned\u0007`"}]"

        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'x'

        $run.Output.Contains([string][char]27) | Should -BeFalse
        $run.Output.Contains([string][char]7) | Should -BeFalse
        $run.Output | Should -Match 'evil'
    }

    It 'changes to a folder with <label> and starts claude there' -ForEach @(
        @{ label = 'spaces'; leaf = 'my project' }
        @{ label = 'brackets and an ampersand'; leaf = 'app [v2] & co' }
        @{ label = 'percent, caret and parentheses'; leaf = '100% ^raw (x86)' }
        @{ label = 'a semicolon and quotes'; leaf = "semi;colon's" }
    ) {
        $target = Join-Path $sandbox.Root "projects\$leaf"
        [void][System.IO.Directory]::CreateDirectory($target)

        Invoke-Launcher -Sandbox $sandbox -Keys 'p', "`"$target`"", 'n', 'x' | Out-Null

        (Get-FakeCall $sandbox).cwd | Should -Be $target
    }

    It 'accepts a Unicode folder passed on the command line' {
        $leaf = 'proj-' + [char]0x00E7 + [char]0x00E3 + 'o-' + [char]0x65E5
        $target = Join-Path $sandbox.Root "projects\$leaf"
        [void][System.IO.Directory]::CreateDirectory($target)

        Invoke-Launcher -Sandbox $sandbox -RawArguments "`"$target`"" -Keys 'n', 'x' | Out-Null

        (Get-FakeCall $sandbox).cwd | Should -Be $target
    }

    It 'keeps the current folder when the new one does not exist' {
        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'p', 'Z:\nope\never', 'n', 'x'

        $run.Output | Should -Match 'Folder not found'
        (Get-FakeCall $sandbox).cwd | Should -Be $sandbox.Project
    }

    It 'starts in the last used folder when launched from the home folder' {
        Invoke-Launcher -Sandbox $sandbox -Keys 'n', 'x' | Out-Null
        Remove-Item -LiteralPath (Join-Path $sandbox.Fake 'calls.jsonl')

        Invoke-Launcher -Sandbox $sandbox -WorkingDirectory $sandbox.Home -Keys 'n', 'x' | Out-Null

        (Get-FakeCall $sandbox).cwd | Should -Be $sandbox.Project
    }

    It 'survives a corrupted recent-folders file' {
        Set-Content -LiteralPath (Join-Path $sandbox.State 'state.json') -Value '{ not json'
        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'n', 'x'
        $run.ExitCode | Should -Be 0
        @(Get-FakeCall $sandbox).Count | Should -Be 1
    }

    It 'asks Windows Terminal for a new tab with the same profile and folder' {
        Copy-Item -LiteralPath (Get-FakeProgram -Name wt) -Destination (Join-Path $sandbox.Bin 'wt.exe')

        $run = Invoke-Launcher -Sandbox $sandbox -Keys 't', 'x'

        $deadline = (Get-Date).AddSeconds(10)
        do { $call = @(Get-FakeCall $sandbox -Program 'wt'); Start-Sleep -Milliseconds 100 } until ($call.Count -gt 0 -or (Get-Date) -gt $deadline)
        $run.Output | Should -Match 'Opened a new Windows Terminal tab'
        $call.Count | Should -Be 1
        $arguments = @($call[0].args)
        $arguments[0..3] -join ' ' | Should -Be '-w 0 new-tab -d'
        $arguments[4] | Should -Be $sandbox.Project
        $arguments | Should -Contain '--spawned'
        $arguments[[array]::IndexOf($arguments, '--profile') + 1] | Should -Be 'default'
    }
}

Describe 'Profiles' {
    BeforeEach {
        $sandbox = New-FakeSandbox
        $workDirectory = Join-Path $sandbox.Root 'claude work'
        [void][System.IO.Directory]::CreateDirectory($workDirectory)
        Set-FakeConfiguration -Sandbox $sandbox -Settings @{
            defaultProfile = 'inherit'
            profiles       = @{
                inherit = @{ configDir = $null }
                native  = @{ configDir = 'default' }
                work    = @{ configDir = $workDirectory; removeEnvironment = @('ANTHROPIC_API_KEY') }
            }
        }
        $parent = @{ CLAUDE_CONFIG_DIR = 'C:\parent-profile'; ANTHROPIC_API_KEY = 'synthetic-not-a-key' }
    }
    AfterEach { Remove-TestDirectory $sandbox.Root }

    It 'inherits the caller environment by default and removes nothing' {
        Invoke-Launcher -Sandbox $sandbox -ExtraEnvironment $parent -Keys 'n', 'x' | Out-Null
        $call = Get-FakeCall $sandbox
        $call.env.CLAUDE_CONFIG_DIR | Should -Be 'C:\parent-profile'
        $call.env.ANTHROPIC_API_KEY | Should -Be 'synthetic-not-a-key'
    }

    It 'unsets CLAUDE_CONFIG_DIR for the native default profile' {
        Invoke-Launcher -Sandbox $sandbox -ExtraEnvironment $parent -RawArguments '--profile native' -Keys 'n', 'x' | Out-Null
        (Get-FakeCall $sandbox).env.CLAUDE_CONFIG_DIR | Should -BeNullOrEmpty
    }

    It 'sets the directory and removes only the listed variables' {
        Invoke-Launcher -Sandbox $sandbox -ExtraEnvironment $parent -RawArguments '--profile work' -Keys 'n', 'x' | Out-Null
        $call = Get-FakeCall $sandbox
        $call.env.CLAUDE_CONFIG_DIR | Should -Be $workDirectory
        $call.env.ANTHROPIC_API_KEY | Should -BeNullOrEmpty
    }

    It 'does not leak one profile into the next after switching' {
        Invoke-Launcher -Sandbox $sandbox -ExtraEnvironment $parent -Keys 'f', 'work', 'n', 'f', 'inherit', 'n', 'x' | Out-Null
        $calls = @(Get-FakeCall $sandbox)
        $calls[0].env.CLAUDE_CONFIG_DIR | Should -Be $workDirectory
        $calls[0].env.ANTHROPIC_API_KEY | Should -BeNullOrEmpty
        $calls[1].env.CLAUDE_CONFIG_DIR | Should -Be 'C:\parent-profile'
        $calls[1].env.ANTHROPIC_API_KEY | Should -Be 'synthetic-not-a-key'
    }

    It 'uses the profile for the session listing too' {
        Invoke-Launcher -Sandbox $sandbox -RawArguments '--profile work' -Keys 'x' | Out-Null
        $query = @(Get-FakeCall $sandbox -IncludeQueries)[0]
        $query.env.CLAUDE_CONFIG_DIR | Should -Be $workDirectory
    }

    It 'accepts an ad-hoc --config-dir' {
        Invoke-Launcher -Sandbox $sandbox -RawArguments "--config-dir `"$workDirectory`"" -Keys 'n', 'x' | Out-Null
        $call = Get-FakeCall $sandbox
        $call.env.CLAUDE_CONFIG_DIR | Should -Be $workDirectory
    }

    It 'never writes into a Claude configuration directory' {
        Invoke-Launcher -Sandbox $sandbox -RawArguments '--profile work' -Keys '', 'n', 'p', '', 'x' | Out-Null
        @(Get-ChildItem -LiteralPath $workDirectory -Recurse -Force).Count | Should -Be 0
    }

    It 'refuses an unknown profile without running claude' {
        $run = Invoke-Launcher -Sandbox $sandbox -RawArguments '--profile nope'
        $run.ExitCode | Should -Be 78
        @(Get-FakeCall $sandbox -IncludeQueries).Count | Should -Be 0
    }

    It 'fails closed on a corrupted configuration' {
        Set-Content -LiteralPath $sandbox.Config -Value '{ "profiles": '
        $run = Invoke-Launcher -Sandbox $sandbox -Keys 'n', 'x'
        $run.ExitCode | Should -Be 78
        $run.Output | Should -Match 'not valid JSON'
        @(Get-FakeCall $sandbox -IncludeQueries).Count | Should -Be 0
    }
}

Describe 'Direct mode (exec)' {
    BeforeEach { $sandbox = New-FakeSandbox }
    AfterEach { Remove-TestDirectory $sandbox.Root }

    It 'passes every argument through exactly' {
        $raw = 'exec --resume -p "a b" "" "say \"hi\"" "C:\dir with space\\" "x&y|z>w" "%PATH%" -- --profile "; calc" --model=haiku -d:filter'

        $run = Invoke-Launcher -Sandbox $sandbox -RawArguments $raw

        $run.ExitCode | Should -Be 0
        $expected = @('--resume', '-p', 'a b', '', 'say "hi"', 'C:\dir with space\', 'x&y|z>w', '%PATH%', '--', '--profile', '; calc', '--model=haiku', '-d:filter')
        $actual = @((Get-FakeCall $sandbox).args)
        $actual.Count | Should -Be $expected.Count
        for ($i = 0; $i -lt $expected.Count; $i++) { $actual[$i] | Should -BeExactly $expected[$i] }
    }

    It 'returns the exit code of claude' {
        Set-FakeScenario -Sandbox $sandbox -Scenario @{ interactiveExit = 42 }
        (Invoke-Launcher -Sandbox $sandbox -RawArguments 'exec anything').ExitCode | Should -Be 42
    }

    It 'runs in the caller folder' {
        Invoke-Launcher -Sandbox $sandbox -RawArguments 'exec attach abcd' | Out-Null
        (Get-FakeCall $sandbox).cwd | Should -Be $sandbox.Project
    }

    It 'refuses shell metacharacters when claude is a batch file' {
        $batch = Join-Path $sandbox.Root 'bin\claude-npm.cmd'
        Set-Content -LiteralPath $batch -Value "@echo off`r`necho ran %*" -Encoding ASCII
        Set-FakeConfiguration -Sandbox $sandbox -Settings @{ claudePath = $batch }
        $marker = Join-Path $sandbox.Root 'pwned.txt'

        $run = Invoke-Launcher -Sandbox $sandbox -RawArguments "exec `"a\`" & echo x > $marker & \`"`""

        $run.ExitCode | Should -Not -Be 0
        $run.Output | Should -Match 'Refusing to pass'
        Test-Path -LiteralPath $marker | Should -BeFalse
    }

    It 'runs a batch-file claude with ordinary arguments' {
        $batch = Join-Path $sandbox.Root 'bin\claude-npm.cmd'
        Set-Content -LiteralPath $batch -Value "@echo off`r`necho ran %*`r`nexit /b 5" -Encoding ASCII
        Set-FakeConfiguration -Sandbox $sandbox -Settings @{ claudePath = $batch }

        $run = Invoke-Launcher -Sandbox $sandbox -RawArguments 'exec agents --json'

        $run.ExitCode | Should -Be 5
        $run.Output | Should -Match 'ran "agents" "--json"'
    }

    It 'rejects unknown launcher options with exit code 64' {
        $run = Invoke-Launcher -Sandbox $sandbox -RawArguments '--continue'
        $run.ExitCode | Should -Be 64
        $run.Output | Should -Match 'moorkeep exec'
    }

    It 'reports version, help and doctor' {
        (Invoke-Launcher -Sandbox $sandbox -RawArguments 'version').Output.Trim() | Should -Match '^\d+\.\d+\.\d+$'
        (Invoke-Launcher -Sandbox $sandbox -RawArguments '--help').Output | Should -Match 'Usage:'
        $doctor = Invoke-Launcher -Sandbox $sandbox -RawArguments 'doctor'
        $doctor.ExitCode | Should -Be 0
        $doctor.Output | Should -Match 'Claude Code:\s+9\.8\.7'
    }

    It 'doctor fails when claude is missing' {
        Set-FakeConfiguration -Sandbox $sandbox -Settings @{ claudePath = 'C:\missing\claude.exe' }
        (Invoke-Launcher -Sandbox $sandbox -RawArguments 'doctor').ExitCode | Should -Be 69
    }
}
