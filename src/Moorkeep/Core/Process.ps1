# Process creation: exact argument passing, scoped environment and Ctrl+C handling.

function ConvertTo-NativeArgument {
    # Quotes one argument following the MSVC runtime rules (CommandLineToArgvW).
    # Windows PowerShell 5.1 drops empty arguments and mangles embedded quotes
    # when it builds a native command line, so Moorkeep builds its own.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Value
    )

    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') {
        return $Value
    }
    $escaped = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    return '"' + $escaped + '"'
}

function ConvertTo-NativeCommandLine {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$ArgumentList = @()
    )

    $quoted = foreach ($argument in $ArgumentList) { ConvertTo-NativeArgument -Value $argument }
    return (@($quoted) -join ' ')
}

function ConvertTo-BatchCommandLine {
    # Batch files are re-parsed by cmd.exe, where no quoting scheme is reliable for
    # these characters. Refuse them instead of risking command injection.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$BatchPath,

        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$ArgumentList = @()
    )

    foreach ($value in @($BatchPath) + @($ArgumentList)) {
        if ($value -match '["&|<>^%!\r\n]') {
            throw "Refusing to pass an argument containing one of `" & | < > ^ % ! or a line break through the batch file '$BatchPath'. Install the native claude.exe or run claude directly."
        }
    }
    $parts = @('"' + $BatchPath + '"')
    foreach ($argument in $ArgumentList) {
        $parts += '"' + [regex]::Replace($argument, '(\\+)$', '$1$1') + '"'
    }
    return '/d /s /c "' + ($parts -join ' ') + '"'
}

function New-ProcessStartDefinition {
    [CmdletBinding(SupportsShouldProcess = $false)]
    [OutputType([System.Diagnostics.ProcessStartInfo])]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Only builds an in-memory object.')]
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,

        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$ArgumentList = @(),

        [string]$WorkingDirectory
    )

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    if ([System.IO.Path]::GetExtension($FilePath) -match '^\.(cmd|bat)$') {
        $startInfo.FileName = Join-Path ([Environment]::SystemDirectory) 'cmd.exe'
        $startInfo.Arguments = ConvertTo-BatchCommandLine -BatchPath $FilePath -ArgumentList $ArgumentList
    }
    else {
        $startInfo.FileName = $FilePath
        $startInfo.Arguments = ConvertTo-NativeCommandLine -ArgumentList $ArgumentList
    }
    $startInfo.UseShellExecute = $false
    if ($WorkingDirectory) { $startInfo.WorkingDirectory = $WorkingDirectory }
    return $startInfo
}

function Add-BatchHardening {
    # A batch target such as an npm shim runs helpers ("node") by bare name, and
    # cmd.exe looks in the current folder first. This variable turns that off.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory = $true)][System.Diagnostics.ProcessStartInfo]$StartInfo,
        [hashtable]$Environment = @{}
    )

    if ((Split-Path -Leaf $StartInfo.FileName) -ne 'cmd.exe') { return $Environment }
    $hardened = $Environment.Clone()
    $hardened['NoDefaultCurrentDirectoryInExePath'] = '1'
    return $hardened
}

function Invoke-WithEnvironment {
    # Applies environment changes only while the script block runs. A $null value
    # removes the variable. The previous environment is always restored.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Changes,

        [Parameter(Mandatory = $true)]
        [scriptblock]$ScriptBlock
    )

    $previous = @{}
    try {
        foreach ($name in @($Changes.Keys)) {
            $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
            Set-ProcessVariable -Name $name -Value $Changes[$name]
        }
        & $ScriptBlock
    }
    finally {
        foreach ($name in @($previous.Keys)) {
            Set-ProcessVariable -Name $name -Value $previous[$name]
        }
    }
}

function Set-ProcessVariable {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Process-scoped and always restored by the caller.')]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        $Value
    )

    # PowerShell turns $null into "" for .NET string parameters, and newer .NET
    # versions keep empty variables. [NullString]::Value really removes it.
    if ($null -eq $Value) {
        [Environment]::SetEnvironmentVariable($Name, [NullString]::Value, 'Process')
    }
    else {
        [Environment]::SetEnvironmentVariable($Name, [string]$Value, 'Process')
    }
}

function Initialize-InterruptGuard {
    if ('Moorkeep.InterruptGuard' -as [type]) { return $true }
    try {
        Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
namespace Moorkeep
{
    public static class InterruptGuard
    {
        private delegate bool Handler(uint controlType);
        private static readonly Handler Swallow = controlType => controlType == 0 || controlType == 1;

        [DllImport("kernel32.dll")]
        private static extern bool SetConsoleCtrlHandler(Handler handler, bool add);

        public static bool Enable() { return SetConsoleCtrlHandler(Swallow, true); }
        public static bool Disable() { return SetConsoleCtrlHandler(Swallow, false); }
    }
}
'@
        return $true
    }
    catch {
        Write-Verbose "Ctrl+C guard unavailable: $($_.Exception.Message)"
        return $false
    }
}

function Invoke-ConsoleProcess {
    # Runs a child attached to this console (no redirection) and returns its exit
    # code. While it runs, Ctrl+C reaches the child; the launcher itself ignores it
    # so that interrupting a child never kills the menu.
    [CmdletBinding()]
    [OutputType([int])]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'StartInfo', Justification = 'Used inside the script block passed to Invoke-WithEnvironment.')]
    param(
        [Parameter(Mandatory = $true)]
        [System.Diagnostics.ProcessStartInfo]$StartInfo,

        [hashtable]$Environment = @{}
    )

    $Environment = Add-BatchHardening -StartInfo $StartInfo -Environment $Environment
    $guarded = Initialize-InterruptGuard
    $treatAsInput = $null
    try {
        $treatAsInput = [Console]::TreatControlCAsInput
        [Console]::TreatControlCAsInput = $false
    }
    catch {
        Write-Verbose 'No interactive console; Ctrl+C mode left unchanged.'
    }

    if ($guarded) { [void][Moorkeep.InterruptGuard]::Enable() }
    $process = $null
    try {
        $process = Invoke-WithEnvironment -Changes $Environment -ScriptBlock {
            [System.Diagnostics.Process]::Start($StartInfo)
        }
        $process.WaitForExit()
        return $process.ExitCode
    }
    finally {
        if ($process) { $process.Dispose() }
        if ($guarded) { [void][Moorkeep.InterruptGuard]::Disable() }
        if ($null -ne $treatAsInput) {
            try { [Console]::TreatControlCAsInput = $treatAsInput }
            catch { Write-Verbose 'Could not restore the Ctrl+C mode.' }
        }
    }
}

function Invoke-CapturedProcess {
    # Runs a short, non-interactive query and captures stdout, with a time limit.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [System.Diagnostics.ProcessStartInfo]$StartInfo,

        [hashtable]$Environment = @{},

        [int]$TimeoutMilliseconds = 10000
    )

    $Environment = Add-BatchHardening -StartInfo $StartInfo -Environment $Environment
    $StartInfo.CreateNoWindow = $true
    $StartInfo.RedirectStandardInput = $true
    $StartInfo.RedirectStandardOutput = $true
    $StartInfo.RedirectStandardError = $true
    $StartInfo.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $StartInfo.StandardErrorEncoding = New-Object System.Text.UTF8Encoding($false)

    $result = [pscustomobject]@{ ExitCode = $null; Output = ''; ErrorOutput = ''; TimedOut = $false }
    $process = $null
    try {
        $process = Invoke-WithEnvironment -Changes $Environment -ScriptBlock {
            [System.Diagnostics.Process]::Start($StartInfo)
        }
        $process.StandardInput.Close()
        $output = $process.StandardOutput.ReadToEndAsync()
        $errorOutput = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutMilliseconds)) {
            $result.TimedOut = $true
            try { $process.Kill() }  # only ever the query process started above
            catch { Write-Verbose 'The query process had already exited.' }
            return $result
        }
        $result.ExitCode = $process.ExitCode
        # A grandchild may keep the pipe open; never wait on it forever.
        if ($output.Wait(2000)) { $result.Output = $output.Result }
        if ($errorOutput.Wait(500)) { $result.ErrorOutput = $errorOutput.Result }
        return $result
    }
    finally {
        if ($process) { $process.Dispose() }
    }
}

function Find-ProgramOnPath {
    # Searches only fully qualified PATH entries. Relative entries and the current
    # directory are ignored, so opening an untrusted project folder cannot change
    # which program runs.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Name,

        [AllowEmptyString()]
        [string]$PathValue = $env:PATH
    )

    foreach ($entry in ($PathValue -split ';')) {
        $directory = $entry.Trim().Trim('"')
        if (-not (Test-FullyQualifiedPath -Path $directory)) { continue }
        foreach ($candidateName in $Name) {
            try { $candidate = [System.IO.Path]::Combine($directory, $candidateName) }
            catch { continue }
            if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
        }
    }
    return $null
}

function Test-FullyQualifiedPath {
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowEmptyString()][AllowNull()][string]$Path)

    if (-not $Path) { return $false }
    return ($Path -match '^[A-Za-z]:[\\/]') -or ($Path -match '^\\\\[^\\/]+[\\/][^\\/]+')
}

function ConvertTo-DisplayText {
    # Session names and paths come from other programs. Strip control and format
    # characters so they cannot inject terminal escape sequences into the menu.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()][AllowEmptyString()]$Text,
        [int]$MaxLength = 0
    )

    if ($null -eq $Text) { return '' }
    $clean = [regex]::Replace([string]$Text, '[\p{Cc}\p{Cf}  ]', ' ')
    if ($MaxLength -gt 3 -and $clean.Length -gt $MaxLength) {
        $clean = $clean.Substring(0, $MaxLength - 3) + '...'
    }
    return $clean
}
