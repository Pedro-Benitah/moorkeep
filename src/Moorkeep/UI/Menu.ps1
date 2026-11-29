# Interactive menu. All console input goes through Read-MenuKey and Read-MenuLine so
# tests can script it, and so that closed input always ends the loop.

function Write-Ui {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Interactive console UI; must not enter the pipeline.')]
    param(
        [AllowEmptyString()][string]$Text = '',
        [ValidateSet('Normal', 'Title', 'Note', 'Success', 'Warning', 'Error')][string]$Style = 'Normal',
        [switch]$NoNewline
    )

    $colors = @{ Title = 'Cyan'; Note = 'DarkGray'; Success = 'Green'; Warning = 'Yellow'; Error = 'Red' }
    if ($Style -eq 'Error') { $Text = "[ERROR] $Text" }
    $parameters = @{ Object = $Text; NoNewline = [bool]$NoNewline }
    if ($colors.ContainsKey($Style)) { $parameters['ForegroundColor'] = $colors[$Style] }
    Write-Host @parameters
}

function Test-InputRedirected {
    try { return [Console]::IsInputRedirected }
    catch { return $true }
}

function Clear-PendingInput {
    try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } }
    catch { Write-Verbose 'No console input buffer to clear.' }
}

function Read-RedirectedLine {
    # A UTF-8 writer may put a byte order mark before the first line.
    $line = Read-StandardInputLine
    if ($null -eq $line) { return $null }
    return $line.TrimStart([char]0xFEFF)
}

function Read-StandardInputLine {
    return [Console]::In.ReadLine()
}

function Read-MenuKey {
    # Returns an upper-case letter, 'ENTER', '?' or 'CTRL+C'. End of input is 'X'.
    [CmdletBinding()]
    [OutputType([string])]
    param()

    if (Test-InputRedirected) {
        $line = Read-RedirectedLine
        if ($null -eq $line) { return 'X' }
        $line = $line.Trim()
        if (-not $line) { return 'ENTER' }
        return $line.Substring(0, 1).ToUpperInvariant()
    }

    try { [Console]::TreatControlCAsInput = $true }
    catch { Write-Verbose 'Ctrl+C mode unavailable.' }
    # Discard escape sequences a terminal may still be sending after a session.
    Start-Sleep -Milliseconds 150
    Clear-PendingInput
    while ($true) {
        $key = [Console]::ReadKey($true)
        if ($key.Key -eq [ConsoleKey]::Escape) {
            Start-Sleep -Milliseconds 60
            Clear-PendingInput
            continue
        }
        $alt = [bool]($key.Modifiers -band [ConsoleModifiers]::Alt)
        $control = [bool]($key.Modifiers -band [ConsoleModifiers]::Control)
        if ($control -and -not $alt -and $key.Key -eq [ConsoleKey]::C) { return 'CTRL+C' }
        if ($control -xor $alt) { continue }  # AltGr (Ctrl+Alt) still types characters
        if ($key.Key -eq [ConsoleKey]::Enter) { return 'ENTER' }
        if ($key.KeyChar -eq '?') { return '?' }
        if ([char]::IsLetter($key.KeyChar)) { return ([string]$key.KeyChar).ToUpperInvariant() }
    }
}

function Read-MenuLine {
    [CmdletBinding()]
    [OutputType([string])]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Interactive prompt.')]
    param([Parameter(Mandatory = $true)][string]$Prompt)

    Write-Host "${Prompt}: " -NoNewline
    if (Test-InputRedirected) { return Read-RedirectedLine }
    try { [Console]::TreatControlCAsInput = $false }
    catch { Write-Verbose 'Ctrl+C mode unavailable.' }
    return $Host.UI.ReadLine()
}

function Get-ActiveProfile {
    param([Parameter(Mandatory = $true)]$App)

    if ($App.AdHocProfile) { return $App.AdHocProfile }
    if ($App.PinnedProfile) { return $App.PinnedProfile }
    return $App.Configuration.Profiles[$App.ProfileName]
}

function Get-AppEnvironment {
    param([Parameter(Mandatory = $true)]$App)

    return Get-ProfileEnvironment -ProfileDefinition (Get-ActiveProfile -App $App)
}

function Get-AppSessionList {
    param([Parameter(Mandatory = $true)]$App)

    # claude is looked up every time, so updates apply to the next action.
    $claude = Find-ClaudeExecutable -ConfiguredPath $App.Configuration.ClaudePath
    return Get-ClaudeSessions -ClaudePath $claude -Environment (Get-AppEnvironment -App $App)
}

function Invoke-AppClaude {
    # Runs claude in the working folder and returns its exit code ($null if it could
    # not start). Failures are shown and never end the menu.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$App,
        [AllowEmptyCollection()][string[]]$ArgumentList = @()
    )

    $claude = Find-ClaudeExecutable -ConfiguredPath $App.Configuration.ClaudePath
    if (-not $claude) {
        Write-Ui $App.Text.ClaudeNotFound -Style Error
        return $null
    }
    if (-not [System.IO.Directory]::Exists($App.Directory)) {
        Write-Ui ($App.Text.FolderGone -f $App.Directory) -Style Error
        return $null
    }
    $code = $null
    try {
        $startInfo = New-ProcessStartDefinition -FilePath $claude -ArgumentList $ArgumentList -WorkingDirectory $App.Directory
        $code = Invoke-ConsoleProcess -StartInfo $startInfo -Environment (Get-AppEnvironment -App $App)
    }
    catch {
        Write-Ui ($App.Text.RunFailed -f $_.Exception.Message) -Style Error
        return $null
    }
    Reset-TerminalState
    if ($code -ne 0) {
        Write-Ui ''
        Write-Ui ($App.Text.ExitCodeWarning -f $code) -Style Warning
    }
    return $code
}

function Get-UnixTimeNow {
    return [double][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
}

function Start-ForegroundSession {
    # A normal interactive session. If it ends because it was sent to the background
    # (/bg exits the CLI on purpose), report it and open the agent view once.
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Interactive menu action chosen by the user.')]
    param(
        [Parameter(Mandatory = $true)]$App,
        [AllowEmptyCollection()][string[]]$ArgumentList = @()
    )

    $before = Get-AppSessionList -App $App
    Add-RecentDirectory -StateFile $App.Paths.StateFile -ProfileName $App.StateKey -Directory $App.Directory
    $code = Invoke-AppClaude -App $App -ArgumentList $ArgumentList
    if (-not $before.Available -or $null -eq $code -or $code -ne 0) { return }
    $after = Get-AppSessionList -App $App
    if (-not $after.Available) { return }

    $moved = @(Select-NewBackgroundSession -Before $before.Sessions -After $after.Sessions -Directory $App.Directory)
    if ($moved.Count -eq 0) { return }

    $now = Get-UnixTimeNow
    $recent = $false
    Write-Ui ''
    foreach ($session in $moved) {
        Write-Ui ($App.Text.MovedToBackground -f $session.Id, $session.Name) -Style Success
        if (Test-RecentBackgroundMove -Session $session -NowMilliseconds $now) { $recent = $true }
    }
    if ($recent -and $App.Configuration.OpenAgentViewAfterBackground) {
        Write-Ui $App.Text.OpeningAgentView -Style Note
        [void](Invoke-AppClaude -App $App -ArgumentList 'agents')  # opened once, never in a loop
    }
    else {
        Write-Ui $App.Text.BackgroundHint -Style Note
    }
}

function Select-ListEntry {
    # Parses a 1-based choice; returns -1 when the answer is not a valid number.
    [CmdletBinding()]
    [OutputType([int])]
    param([AllowNull()][string]$Answer, [int]$Count)

    $number = 0
    if ($null -ne $Answer -and [int]::TryParse($Answer.Trim(), [ref]$number) -and $number -ge 1 -and $number -le $Count) {
        return $number - 1
    }
    return -1
}

function Select-WorkingFolder {
    param([Parameter(Mandatory = $true)]$App)

    $options = New-Object System.Collections.ArrayList
    $candidates = @(Get-RecentDirectory -StateFile $App.Paths.StateFile -ProfileName $App.StateKey)
    $candidates += @($App.LastSessions | ForEach-Object { $_.Directory })
    foreach ($candidate in $candidates) {
        if ($options.Count -ge 9 -or -not $candidate -or -not [System.IO.Directory]::Exists($candidate)) { continue }
        $duplicate = $false
        foreach ($option in $options) { if (Test-SameDirectory -First $option -Second $candidate) { $duplicate = $true } }
        if (-not $duplicate) { [void]$options.Add($candidate) }
    }

    Write-Ui ''
    Write-Ui $App.Text.FolderTitle -Style Title
    Write-Ui ($App.Text.FolderCurrent -f (ConvertTo-DisplayText $App.Directory))
    for ($index = 0; $index -lt $options.Count; $index++) {
        Write-Ui ('  [{0}] {1}' -f ($index + 1), (ConvertTo-DisplayText $options[$index]))
    }
    Write-Ui $App.Text.FolderHelp -Style Note
    $answer = Read-MenuLine -Prompt $App.Text.FolderPrompt
    if ($null -eq $answer -or -not $answer.Trim()) { return }

    $choice = Select-ListEntry -Answer $answer -Count $options.Count
    if ($choice -ge 0) { $answer = $options[$choice] }
    $resolved = Resolve-WorkspaceDirectory -InputText $answer -BaseDirectory $App.Directory
    if (-not $resolved.Success) {
        Write-Ui ($App.Text.FolderNotFound -f (ConvertTo-DisplayText $answer)) -Style Error
        return
    }
    $App.Directory = $resolved.Path
    Add-RecentDirectory -StateFile $App.Paths.StateFile -ProfileName $App.StateKey -Directory $App.Directory
    Write-Ui ($App.Text.FolderSet -f (ConvertTo-DisplayText $App.Directory)) -Style Success
}

function Connect-BackgroundSession {
    param([Parameter(Mandatory = $true)]$App)

    $list = Get-AppSessionList -App $App
    if (-not $list.Available) {
        Write-SessionListNotice -App $App -List $list
        return
    }
    $background = @($list.Sessions | Where-Object { $_.Kind -eq 'background' -and $_.Id } | Select-Object -First 20)
    Write-Ui ''
    Write-Ui $App.Text.AttachTitle -Style Title
    if ($background.Count -eq 0) {
        Write-Ui $App.Text.AttachNone -Style Note
        return
    }
    for ($index = 0; $index -lt $background.Count; $index++) {
        $session = $background[$index]
        $line = '  [{0}] {1}  {2,-8} {3}  ({4})' -f ($index + 1), $session.Id, $session.State, $session.Name, (ConvertTo-DisplayText $session.Directory)
        Write-Ui (ConvertTo-DisplayText $line -MaxLength 160)
    }
    $choice = Select-ListEntry -Answer (Read-MenuLine -Prompt $App.Text.AttachPrompt) -Count $background.Count
    if ($choice -lt 0) {
        Write-Ui $App.Text.InvalidChoice -Style Note
        return
    }
    [void](Invoke-AppClaude -App $App -ArgumentList 'attach', $background[$choice].Id)
}

function Switch-ActiveProfile {
    # Explicit, manual choice only. Moorkeep never switches profiles by itself.
    param([Parameter(Mandatory = $true)]$App)

    $names = @($App.Configuration.Profiles.Keys)
    if ($names.Count -lt 2) {
        Write-Ui $App.Text.ProfileOnlyOne -Style Note
        return
    }
    Write-Ui ''
    Write-Ui $App.Text.ProfileTitle -Style Title
    for ($index = 0; $index -lt $names.Count; $index++) {
        $directory = Get-ProfileConfigDirectory -ProfileDefinition $App.Configuration.Profiles[$names[$index]]
        if (-not $directory) { $directory = $App.Text.ConfigDirDefault }
        Write-Ui ('  [{0}] {1}  -  {2}' -f ($index + 1), $names[$index], $directory)
    }
    $answer = Read-MenuLine -Prompt $App.Text.ProfilePrompt
    $choice = Select-ListEntry -Answer $answer -Count $names.Count
    if ($choice -lt 0 -and $answer) {
        for ($index = 0; $index -lt $names.Count; $index++) {
            if ($names[$index] -eq $answer.Trim()) { $choice = $index }
        }
    }
    if ($choice -lt 0) {
        Write-Ui $App.Text.InvalidChoice -Style Note
        return
    }
    $App.ProfileName = $names[$choice]
    $App.StateKey = $names[$choice]
    $App.AdHocProfile = $null
    $App.PinnedProfile = $null
    $App.LastSessions = @()
    Write-Ui ($App.Text.ProfileSet -f $App.ProfileName) -Style Success
}

function Get-ParallelSessionLaunch {
    # Everything the new instance needs to run under exactly the same profile.
    param(
        [Parameter(Mandatory = $true)]$App,
        [AllowNull()][string]$TerminalPath
    )

    $parameters = @{
        TerminalPath   = $TerminalPath
        PowerShellPath = Get-CurrentPowerShellPath
        EntryScript    = $App.EntryScript
        Directory      = $App.Directory
        LauncherConfig = $App.LauncherConfig
        LauncherState  = $App.LauncherState
    }
    if ($App.AdHocProfile) {
        $parameters['ConfigDirectory'] = $App.AdHocProfile.Directory
    }
    else {
        $parameters['ProfileName'] = $App.ProfileName
        if ($App.Configuration.Profiles[$App.ProfileName].Mode -eq 'inherit') {
            # A new tab may not inherit this shell's variable: state it explicitly.
            $effective = Get-ProfileConfigDirectory -ProfileDefinition (Get-ActiveProfile -App $App)
            if (-not $effective) { $effective = 'default' }
            $parameters['PinClaudeConfig'] = $effective
        }
    }
    return Get-NewSessionLaunch @parameters
}

function Open-ParallelSession {
    param([Parameter(Mandatory = $true)]$App)

    try {
        $launch = Get-ParallelSessionLaunch -App $App -TerminalPath (Find-WindowsTerminal)
        $environment = Get-ProfileEnvironment -ProfileDefinition (Get-ActiveProfile -App $App) -ForPowerShellChild
        Start-NewSessionLaunch -Launch $launch -Environment $environment
        if ($launch.Kind -eq 'tab') { Write-Ui $App.Text.TabOpened -Style Success }
        else { Write-Ui $App.Text.WindowOpened -Style Success }
    }
    catch {
        Write-Ui ($App.Text.TabFailed -f $_.Exception.Message) -Style Error
    }
}

function Open-ProfileShell {
    param([Parameter(Mandatory = $true)]$App)

    Write-Ui ''
    Write-Ui ($App.Text.ShellIntro -f (ConvertTo-DisplayText $App.Directory)) -Style Note
    Write-Ui $App.Text.ShellExamples -Style Note
    Write-Ui $App.Text.ShellExit -Style Note
    try {
        $startInfo = New-ProcessStartDefinition -FilePath (Get-CurrentPowerShellPath) -ArgumentList '-NoLogo', '-NoProfile', '-NoExit' -WorkingDirectory $App.Directory
        $environment = Get-ProfileEnvironment -ProfileDefinition (Get-ActiveProfile -App $App) -ForPowerShellChild
        [void](Invoke-ConsoleProcess -StartInfo $startInfo -Environment $environment)
    }
    catch {
        Write-Ui ($App.Text.ShellFailed -f $_.Exception.Message) -Style Error
    }
    Reset-TerminalState
}

function Write-SessionListNotice {
    param([Parameter(Mandatory = $true)]$App, [Parameter(Mandatory = $true)]$List)

    switch ($List.Reason) {
        'missing' { Write-Ui $App.Text.ClaudeNotFound -Style Error }
        'timeout' { Write-Ui $App.Text.ListTimeout -Style Warning }
        'unsupported' { Write-Ui $App.Text.ListUnsupported -Style Warning }
        default { Write-Ui $App.Text.ListError -Style Warning }
    }
}

function Show-MainMenu {
    param([Parameter(Mandatory = $true)]$App, [Parameter(Mandatory = $true)]$List)

    $width = 100
    try { $width = [Math]::Max(60, [Math]::Min(120, $Host.UI.RawUI.WindowSize.Width - 1)) }
    catch { Write-Verbose 'Window width unavailable.' }
    $rule = '-' * $width

    $profileLabel = $App.ProfileName
    if ($App.AdHocProfile) { $profileLabel = '--config-dir' }
    $directory = Get-ProfileConfigDirectory -ProfileDefinition (Get-ActiveProfile -App $App)

    Write-Ui ''
    Write-Ui $rule -Style Title
    Write-Ui " Moorkeep $($App.Version)  |  $($App.Text.ProfileLine -f $profileLabel)" -Style Title
    if ($directory) {
        Write-Ui ($App.Text.ConfigDirLine -f (ConvertTo-DisplayText $directory))
        if (-not [System.IO.Directory]::Exists($directory)) { Write-Ui $App.Text.ConfigDirNew -Style Note }
    }
    else {
        Write-Ui ($App.Text.ConfigDirLine -f $App.Text.ConfigDirDefault)
    }
    Write-Ui ($App.Text.FolderLine -f (ConvertTo-DisplayText $App.Directory))
    if (Test-SameDirectory -First $App.Directory -Second $env:USERPROFILE) { Write-Ui $App.Text.HomeFolderHint -Style Note }

    if ($List.Available) {
        $active = @($List.Sessions | Where-Object { $_.IsRunning })
        $background = @($active | Where-Object { $_.Kind -eq 'background' })
        Write-Ui ($App.Text.SessionsSummary -f $background.Count, ($active.Count - $background.Count))
        foreach ($session in @($background | Select-Object -First 6)) {
            $line = '   {0}  {1,-8} {2}  ({3})' -f $session.Id, $session.State, $session.Name, (ConvertTo-DisplayText $session.Directory)
            Write-Ui (ConvertTo-DisplayText $line -MaxLength $width) -Style Note
        }
        if ($background.Count -gt 6) { Write-Ui $App.Text.SessionsMore -Style Note }
    }
    else {
        Write-SessionListNotice -App $App -List $List
    }

    Write-Ui $rule -Style Title
    foreach ($item in 'MenuAgentView', 'MenuNew', 'MenuContinue', 'MenuResume', 'MenuAttach', 'MenuFolder', 'MenuTab') {
        Write-Ui $App.Text[$item]
    }
    if ($App.Configuration.Profiles.Count -gt 1) { Write-Ui $App.Text.MenuProfile }
    Write-Ui $App.Text.MenuShell
    Write-Ui $App.Text.MenuExit
    Write-Ui $App.Text.MenuPrompt -NoNewline
}

function Start-MoorkeepMenu {
    [CmdletBinding()]
    [OutputType([int])]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Interactive loop.')]
    param([Parameter(Mandatory = $true)]$App)

    Reset-TerminalState
    while ($true) {
        $list = Get-AppSessionList -App $App
        $App.LastSessions = @($list.Sessions)
        Show-MainMenu -App $App -List $list
        $key = Read-MenuKey
        Write-Ui $key
        switch ($key) {
            'ENTER' { [void](Invoke-AppClaude -App $App -ArgumentList 'agents') }
            'N' { Start-ForegroundSession -App $App }
            'C' { Start-ForegroundSession -App $App -ArgumentList '--continue' }
            'R' { Start-ForegroundSession -App $App -ArgumentList '--resume' }
            'A' { Connect-BackgroundSession -App $App }
            'P' { Select-WorkingFolder -App $App }
            'T' { Open-ParallelSession -App $App }
            'F' { Switch-ActiveProfile -App $App }
            'S' { Open-ProfileShell -App $App }
            '?' {
                Write-Ui ''
                $first = $true
                foreach ($line in $App.Text.HelpText) {
                    if ($first) { Write-Ui $line -Style Title; $first = $false }
                    else { Write-Ui $line }
                }
            }
            'CTRL+C' { Write-Ui $App.Text.CtrlCHint -Style Note }
            'X' {
                Write-Ui $App.Text.Goodbye -Style Note
                return 0
            }
            default { Write-Ui $App.Text.UnknownOption -Style Note }
        }
    }
}
