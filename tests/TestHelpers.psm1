# Shared test plumbing. Everything lives in a temporary folder: no real Claude Code,
# no real profile, no real launcher configuration.

$script:RepositoryRoot = Split-Path -Parent $PSScriptRoot

function Get-RepositoryRoot { return $script:RepositoryRoot }

function Get-LongPath {
    # TEMP may be an 8.3 short path (RUNNER~1); programs report the long form.
    param([string]$Path)
    if (-not ('MoorkeepTests.NativePath' -as [type])) {
        Add-Type -Namespace MoorkeepTests -Name NativePath -MemberDefinition '[DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern uint GetLongPathName(string shortPath, System.Text.StringBuilder longPath, uint size);'
    }
    $buffer = New-Object System.Text.StringBuilder 1024
    if ([MoorkeepTests.NativePath]::GetLongPathName($Path, $buffer, 1024) -eq 0) { return $Path }
    return $buffer.ToString()
}

function Get-TestRoot { return (Get-LongPath ([System.IO.Path]::GetTempPath())).TrimEnd('\') }

function New-TestDirectory {
    param([string]$Label = 'case')
    $path = Join-Path (Get-TestRoot) ("moorkeep-test-$Label-" + [Guid]::NewGuid().ToString('N').Substring(0, 10))
    [void][System.IO.Directory]::CreateDirectory($path)
    return $path
}

function Remove-TestDirectory {
    param([string]$Path)
    if (-not $Path -or $Path -notlike (Join-Path (Get-TestRoot) 'moorkeep-test-*')) { return }
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        try {
            if ([System.IO.Directory]::Exists($Path)) { [System.IO.Directory]::Delete($Path, $true) }
            return
        }
        catch { Start-Sleep -Milliseconds 150 }
    }
}

function Get-FakeProgram {
    # Compiles the double once per source version with the in-box C# compiler.
    param([ValidateSet('claude', 'wt')][string]$Name = 'claude')

    $source = Join-Path $PSScriptRoot 'Fixtures\FakeClaude.cs'
    $hash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.Substring(0, 12)
    $directory = Join-Path ([System.IO.Path]::GetTempPath()) "moorkeep-fake-$hash"
    [void][System.IO.Directory]::CreateDirectory($directory)
    $target = Join-Path $directory "$Name.exe"
    if (-not (Test-Path -LiteralPath $target)) {
        $compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
        $kind = 'exe'
        if ($Name -eq 'wt') { $kind = 'winexe' }
        $output = & $compiler -nologo "-target:$kind" "-out:$target" $source
        if ($LASTEXITCODE -ne 0) { throw "Could not compile the test double: $output" }
    }
    return $target
}

function New-FakeSandbox {
    # A self-contained world: fake claude, config, state, a home folder and projects.
    param([hashtable]$Scenario = @{})

    $root = New-TestDirectory -Label 'sandbox'
    foreach ($name in 'bin', 'fake', 'state', 'home', 'projects\alpha') {
        [void][System.IO.Directory]::CreateDirectory((Join-Path $root $name))
    }
    $claude = Join-Path $root 'bin\claude.exe'
    Copy-Item -LiteralPath (Get-FakeProgram -Name claude) -Destination $claude
    $sandbox = [pscustomobject]@{
        Root    = $root
        Claude  = $claude
        Bin     = Join-Path $root 'bin'
        Fake    = Join-Path $root 'fake'
        State   = Join-Path $root 'state'
        Home    = Join-Path $root 'home'
        Project = Join-Path $root 'projects\alpha'
        Config  = Join-Path $root 'config.json'
    }
    Set-FakeScenario -Sandbox $sandbox -Scenario $Scenario
    Set-FakeConfiguration -Sandbox $sandbox
    return $sandbox
}

function Write-Utf8File {
    param([string]$Path, [string]$Content)
    [System.IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding($false)))
}

function Set-FakeScenario {
    param($Sandbox, [hashtable]$Scenario)
    $lines = foreach ($key in $Scenario.Keys) { "$key=$($Scenario[$key])" }
    Write-Utf8File -Path (Join-Path $Sandbox.Fake 'scenario.txt') -Content (@($lines) -join "`n")
}

function Set-FakeSessions {
    param($Sandbox, [string]$Json, [switch]$AfterRun)
    $file = 'sessions.json'
    if ($AfterRun) { $file = 'after.json' }
    Write-Utf8File -Path (Join-Path $Sandbox.Fake $file) -Content $Json
}

function Set-FakeConfiguration {
    param($Sandbox, [hashtable]$Settings = @{})
    $configuration = @{ schemaVersion = 1; claudePath = $Sandbox.Claude; language = 'en' }
    foreach ($key in $Settings.Keys) { $configuration[$key] = $Settings[$key] }
    Write-Utf8File -Path $Sandbox.Config -Content ($configuration | ConvertTo-Json -Depth 6)
}

function Get-FakeCall {
    param($Sandbox, [string]$Program = 'claude', [switch]$IncludeQueries)
    $file = Join-Path $Sandbox.Fake 'calls.jsonl'
    if (-not (Test-Path -LiteralPath $file)) { return }
    foreach ($line in [System.IO.File]::ReadAllLines($file)) {
        if (-not $line) { continue }
        $call = ConvertFrom-Json -InputObject $line
        if ($call.program -ne $Program) { continue }
        $arguments = @($call.args)
        $isQuery = ($arguments.Count -ge 2 -and $arguments[0] -eq 'agents' -and $arguments[1] -eq '--json')
        if ($isQuery -and -not $IncludeQueries) { continue }
        $call
    }
}

function Get-SandboxEnvironment {
    # The only environment the launcher under test sees for anything that matters.
    param($Sandbox)
    return @{
        MOORKEEP_CONFIG             = $Sandbox.Config
        MOORKEEP_STATE_DIR          = $Sandbox.State
        MOORKEEP_FAKE_DIR           = $Sandbox.Fake
        USERPROFILE                 = $Sandbox.Home
        PATH                        = "$($Sandbox.Bin);$env:SystemRoot\System32;$env:SystemRoot"
        CLAUDE_CONFIG_DIR           = $null
        ANTHROPIC_API_KEY           = $null
        ANTHROPIC_BASE_URL          = $null
        PSExecutionPolicyPreference = $null
        NoDefaultCurrentDirectoryInExePath = $null
        MOORKEEP_SHIM               = $null
        MOORKEEP_PREVIOUS_PSEP      = $null
        MOORKEEP_PREVIOUS_PSMODULEPATH = $null
        MOORKEEP_FROM_CMD           = $null
    }
}

function Invoke-TestProcess {
    param(
        [string]$FilePath,
        [string]$Arguments,
        [string]$WorkingDirectory,
        [string[]]$InputLines = @(),
        [hashtable]$Environment = @{},
        [int]$TimeoutSeconds = 90
    )

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $FilePath
    $startInfo.Arguments = $Arguments
    $startInfo.WorkingDirectory = $WorkingDirectory
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true

    $previous = @{}
    foreach ($name in $Environment.Keys) {
        $previous[$name] = [Environment]::GetEnvironmentVariable($name)
        $value = $Environment[$name]
        if ($null -eq $value) { [Environment]::SetEnvironmentVariable($name, [NullString]::Value) }
        else { [Environment]::SetEnvironmentVariable($name, [string]$value) }
    }
    # On a UTF-8 console, .NET Framework writes a byte order mark to the child's stdin
    # before the first key. Use an encoding without one while the writer is created.
    $inputEncoding = $null
    try {
        if ([Console]::InputEncoding.GetPreamble().Length -gt 0) {
            $inputEncoding = [Console]::InputEncoding
            [Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false)
        }
    }
    catch { Write-Verbose 'No console input encoding to adjust.' }
    try { $process = [System.Diagnostics.Process]::Start($startInfo) }
    finally {
        if ($inputEncoding) { [Console]::InputEncoding = $inputEncoding }
        foreach ($name in $previous.Keys) {
            if ($null -eq $previous[$name]) { [Environment]::SetEnvironmentVariable($name, [NullString]::Value) }
            else { [Environment]::SetEnvironmentVariable($name, $previous[$name]) }
        }
    }
    $output = $process.StandardOutput.ReadToEndAsync()
    $errorOutput = $process.StandardError.ReadToEndAsync()
    foreach ($line in $InputLines) { $process.StandardInput.WriteLine($line) }
    $process.StandardInput.Close()
    if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
        $process.Kill()
        throw "Timed out (possible menu loop): $FilePath $Arguments"
    }
    return [pscustomobject]@{
        ExitCode = $process.ExitCode
        Output   = $output.Result + $errorOutput.Result
    }
}

function Invoke-Launcher {
    # Runs the real entry script in a new PowerShell of the same edition as the tests.
    # -RawArguments is the argument string exactly as it appears on the command line.
    param(
        $Sandbox,
        [string]$RawArguments = '',
        [string[]]$Keys = @('x'),
        [string]$WorkingDirectory,
        [hashtable]$ExtraEnvironment = @{},
        [string]$EntryScript = (Join-Path $script:RepositoryRoot 'src\moorkeep.ps1')
    )

    if (-not $WorkingDirectory) { $WorkingDirectory = $Sandbox.Project }
    $environment = Get-SandboxEnvironment -Sandbox $Sandbox
    foreach ($name in $ExtraEnvironment.Keys) { $environment[$name] = $ExtraEnvironment[$name] }
    $powershell = (Get-Process -Id $PID).Path
    $arguments = "-NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File `"$EntryScript`" $RawArguments"
    return Invoke-TestProcess -FilePath $powershell -Arguments $arguments -WorkingDirectory $WorkingDirectory -InputLines $Keys -Environment $environment
}

Export-ModuleMember -Function *
