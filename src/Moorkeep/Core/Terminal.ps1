# Windows Terminal integration, the fallback window and terminal state recovery.

function Find-WindowsTerminal {
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyString()][string]$PathValue = $env:PATH)

    return Find-ProgramOnPath -Name 'wt.exe' -PathValue $PathValue
}

function Get-NewSessionLaunch {
    # Describes how to open another Moorkeep instance for a parallel session.
    # Profile and folder travel as arguments because a new Windows Terminal tab does
    # not necessarily inherit this process's environment.
    [CmdletBinding()]
    param(
        [AllowNull()][string]$TerminalPath,
        [Parameter(Mandatory = $true)][string]$PowerShellPath,
        [Parameter(Mandatory = $true)][string]$EntryScript,
        [Parameter(Mandatory = $true)][string]$Directory,
        [AllowNull()][string]$ProfileName,
        [AllowNull()][string]$ConfigDirectory,
        # Effective CLAUDE_CONFIG_DIR ("default" = unset) of an inheriting profile.
        [AllowNull()][string]$PinClaudeConfig,
        [AllowNull()][string]$LauncherConfig,
        [AllowNull()][string]$LauncherState
    )

    $launcher = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'RemoteSigned', '-File', $EntryScript)
    if ($ConfigDirectory) { $launcher += @('--config-dir', $ConfigDirectory) }
    elseif ($ProfileName) {
        # The profile name always travels: it carries the isolation rules.
        $launcher += @('--profile', $ProfileName)
        if ($PinClaudeConfig) { $launcher += @('--pin-claude-config', $PinClaudeConfig) }
    }
    if ($LauncherConfig) { $launcher += @('--launcher-config', $LauncherConfig) }
    if ($LauncherState) { $launcher += @('--launcher-state', $LauncherState) }
    # Internal flag: use this folder, keep the window open on failure and do not
    # leak the -ExecutionPolicy above into claude.
    $launcher += '--spawned'

    if ($TerminalPath) {
        $arguments = @('-w', '0', 'new-tab', '-d', $Directory, $PowerShellPath) + $launcher
        # wt.exe treats ';' as a command separator unless it is escaped.
        $escaped = foreach ($argument in $arguments) { $argument.Replace(';', '\;') }
        return [pscustomobject]@{
            Kind             = 'tab'
            FilePath         = $TerminalPath
            Arguments        = ConvertTo-NativeCommandLine -ArgumentList $escaped
            WorkingDirectory = $Directory
        }
    }
    return [pscustomobject]@{
        Kind             = 'window'
        FilePath         = $PowerShellPath
        Arguments        = ConvertTo-NativeCommandLine -ArgumentList $launcher
        WorkingDirectory = $Directory
    }
}

function Start-NewSessionLaunch {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Interactive menu action chosen by the user.')]
    param(
        [Parameter(Mandatory = $true)]$Launch,
        [hashtable]$Environment = @{}
    )

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $Launch.FilePath
    $startInfo.Arguments = $Launch.Arguments
    $startInfo.WorkingDirectory = $Launch.WorkingDirectory
    # ShellExecute gives the fallback its own console window.
    $startInfo.UseShellExecute = $true
    Invoke-WithEnvironment -Changes $Environment -ScriptBlock {
        $process = [System.Diagnostics.Process]::Start($startInfo)
        if ($process) { $process.Dispose() }
    }
}

function Reset-TerminalState {
    # Safety net if a child leaves the alternate screen, mouse capture or a hidden
    # cursor behind. Harmless otherwise.
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Restores console defaults.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Writes terminal control sequences.')]
    param()

    try {
        if (-not [Console]::IsOutputRedirected -and $Host.UI.SupportsVirtualTerminal) {
            $escape = [char]27
            # "ESC 7" first: outside the alternate screen, ?1049l still restores the
            # saved cursor and would jump to the top, over earlier output.
            Write-Host -NoNewline "${escape}7$escape[?1049l$escape[?1000l$escape[?1002l$escape[?1003l$escape[?1006l$escape[?2004l$escape[0m$escape[?25h"
        }
        $Host.UI.RawUI.WindowTitle = 'Moorkeep'
    }
    catch {
        Write-Verbose "Terminal reset skipped: $($_.Exception.Message)"
    }
}

function Get-CurrentPowerShellPath {
    return (Get-Process -Id $PID).Path
}
