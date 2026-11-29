# Command line parsing and the public entry point.

$script:ExitUsage = 64
$script:ExitUnavailable = 69
$script:ExitConfiguration = 78

function Get-MoorkeepVersion {
    $manifest = Import-PowerShellDataFile -LiteralPath (Join-Path $script:ModuleRoot 'Moorkeep.psd1')
    return [string]$manifest.ModuleVersion
}

function Resolve-MoorkeepArgument {
    # "powershell -File" rewrites arguments such as -d:filter into two, so $args cannot
    # be trusted for pass-through. When the process was started with -File pointing at
    # the calling script, read the untouched command line instead.
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory = $true)][string]$ScriptPath,
        [AllowEmptyCollection()][AllowNull()][object[]]$Fallback = @(),
        [Parameter(Mandatory = $true)][int]$CallDepth,
        [string[]]$CommandLine = [Environment]::GetCommandLineArgs()
    )

    if ($CallDepth -le 1) {
        for ($index = 1; $index -lt $CommandLine.Count - 1; $index++) {
            if ($CommandLine[$index] -notmatch '^[-/]f(ile)?\z') { continue }
            $script = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine([Environment]::CurrentDirectory, $CommandLine[$index + 1]))
            if (-not [string]::Equals($script, $ScriptPath, [StringComparison]::OrdinalIgnoreCase)) { break }
            # A process started with -ExecutionPolicy exports it to children: undo that.
            $hostOptions = @($CommandLine[1..$index])
            if ($env:MOORKEEP_SHIM -ne '1' -and @($hostOptions | Where-Object { $_ -match '^[-/](ep|ex[a-z]*)\z' }).Count -gt 0) {
                $env:MOORKEEP_SHIM = '1'
                $env:MOORKEEP_PREVIOUS_PSEP = $null
            }
            return [string[]]@($CommandLine | Select-Object -Skip ($index + 2))
        }
    }
    return [string[]]@($Fallback | ForEach-Object { [string]$_ })
}

function ConvertFrom-LauncherArgument {
    [CmdletBinding()]
    param([AllowEmptyCollection()][AllowEmptyString()][string[]]$ArgumentList = @())

    $options = [pscustomobject]@{
        Command         = 'menu'
        ProfileName     = $null
        ConfigDirectory = $null
        Directory       = $null
        UseCurrent      = $false
        PassThrough     = @()
        PinClaudeConfig = $null
        LauncherConfig  = $null
        LauncherState   = $null
    }
    $index = 0
    while ($index -lt $ArgumentList.Count) {
        $argument = $ArgumentList[$index]
        switch -CaseSensitive ($argument) {
            '--profile' {
                if ($index + 1 -ge $ArgumentList.Count -or -not $ArgumentList[$index + 1]) { throw '--profile needs a profile name.' }
                $options.ProfileName = $ArgumentList[++$index]
            }
            '--config-dir' {
                if ($index + 1 -ge $ArgumentList.Count -or -not $ArgumentList[$index + 1]) { throw '--config-dir needs a folder.' }
                $options.ConfigDirectory = $ArgumentList[++$index]
            }
            '--here' { $options.UseCurrent = $true }
            # Internal: how Moorkeep hands its context to a tab or window it opens.
            { $_ -cin '--pin-claude-config', '--launcher-config', '--launcher-state' } {
                if ($index + 1 -ge $ArgumentList.Count -or -not $ArgumentList[$index + 1]) { throw "$argument needs a value." }
                $property = @{ '--pin-claude-config' = 'PinClaudeConfig'; '--launcher-config' = 'LauncherConfig'; '--launcher-state' = 'LauncherState' }[$argument]
                $options.$property = $ArgumentList[++$index]
            }
            '--spawned' { $options.UseCurrent = $true }
            'exec' {
                # Everything after "exec" belongs to claude, untouched.
                $options.Command = 'exec'
                if ($index + 1 -lt $ArgumentList.Count) {
                    $options.PassThrough = @($ArgumentList[($index + 1)..($ArgumentList.Count - 1)])
                }
                $index = $ArgumentList.Count
            }
            { $_ -cin 'doctor', 'version', 'help' } { $options.Command = $_ }
            { $_ -cin '--version', '-v' } { $options.Command = 'version' }
            { $_ -cin '--help', '-h', '/?' } { $options.Command = 'help' }
            default {
                if ($argument.StartsWith('-')) { throw "Unknown option '$argument'. To pass options to claude, use: moorkeep exec <claude arguments>" }
                if ($options.Directory) { throw "Unexpected argument '$argument'." }
                $options.Directory = $argument
            }
        }
        $index++
    }
    if ($options.ProfileName -and $options.ConfigDirectory) { throw 'Use either --profile or --config-dir, not both.' }
    if ($options.PinClaudeConfig -and -not $options.ProfileName) { throw '--pin-claude-config requires --profile.' }
    return $options
}

function Get-UsageText {
    return @(
        "Moorkeep $(Get-MoorkeepVersion) - a persistent Windows console for Claude Code sessions (unofficial)."
        ''
        'Usage:'
        '  moorkeep [--profile <name> | --config-dir <folder>] [<folder> | --here]   open the menu'
        '  moorkeep.ps1 [--profile <name> | --config-dir <folder>] exec <claude args>  run claude (PowerShell only)'
        '  moorkeep [--profile <name>] doctor                                        check the setup'
        '  moorkeep version | help'
    )
}

function New-AppContext {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Only builds an in-memory object.')]
    param(
        [Parameter(Mandatory = $true)]$Options,
        [Parameter(Mandatory = $true)]$Configuration,
        [Parameter(Mandatory = $true)]$Paths,
        [Parameter(Mandatory = $true)][string]$EntryScript
    )

    $profileName = $Options.ProfileName
    if (-not $profileName) { $profileName = $Configuration.DefaultProfile }
    $adHoc = $null
    $stateKey = $profileName
    if ($Options.ConfigDirectory) {
        $directory = Resolve-ProfileDirectory -Value $Options.ConfigDirectory -Context '--config-dir'
        # Keep the configured isolation rules of a profile that uses the same folder.
        $match = @($Configuration.Profiles.Values | Where-Object { $_.Mode -eq 'directory' -and (Test-SameDirectory -First $_.Directory -Second $directory) })
        $remove = @()
        if ($match.Count -gt 0) { $remove = @($match[0].RemoveEnvironment) }
        $adHoc = [pscustomobject]@{ Name = '--config-dir'; Mode = 'directory'; Directory = $directory; RemoveEnvironment = $remove }
        $stateKey = '@custom'
    }
    elseif (-not $Configuration.Profiles.Contains($profileName)) {
        throw "Profile '$profileName' is not defined. Available: $(@($Configuration.Profiles.Keys) -join ', ')."
    }
    else {
        # Normalize the spelling so state and new tabs use the configured name.
        $profileName = @($Configuration.Profiles.Keys | Where-Object { $_ -eq $profileName })[0]
        $stateKey = $profileName
    }

    $pinned = $null
    if ($Options.PinClaudeConfig) {
        $base = $Configuration.Profiles[$profileName]
        $mode = 'default'
        $pinnedDirectory = $null
        if ($Options.PinClaudeConfig -cne 'default') {
            $mode = 'directory'
            $pinnedDirectory = Resolve-ProfileDirectory -Value $Options.PinClaudeConfig -Context '--pin-claude-config'
        }
        $pinned = [pscustomobject]@{ Name = $profileName; Mode = $mode; Directory = $pinnedDirectory; RemoveEnvironment = @($base.RemoveEnvironment) }
    }
    $launcherConfig = $Options.LauncherConfig
    if (-not $launcherConfig) { $launcherConfig = $env:MOORKEEP_CONFIG }
    $launcherState = $Options.LauncherState
    if (-not $launcherState) { $launcherState = $env:MOORKEEP_STATE_DIR }

    return [pscustomobject]@{
        Configuration = $Configuration
        Paths         = $Paths
        ProfileName   = $profileName
        StateKey      = $stateKey
        AdHocProfile  = $adHoc
        PinnedProfile  = $pinned
        LauncherConfig = $launcherConfig
        LauncherState  = $launcherState
        Directory     = $null
        EntryScript   = $EntryScript
        Version       = Get-MoorkeepVersion
        Text          = Get-UiStrings -Language $Configuration.Language
        LastSessions  = @()
    }
}

function Invoke-Doctor {
    [CmdletBinding()]
    [OutputType([int])]
    param([Parameter(Mandatory = $true)]$Options, [Parameter(Mandatory = $true)]$Paths)

    $problems = 0
    Write-Ui "Moorkeep $(Get-MoorkeepVersion)" -Style Title
    Write-Ui "PowerShell:        $($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))"
    $source = $Paths.ConfigFile
    if (-not (Test-Path -LiteralPath $source)) { $source = "$source (not found; using defaults)" }
    Write-Ui "Configuration:     $source"
    try {
        $configuration = Read-MoorkeepConfiguration -Path $Paths.ConfigFile
        $app = New-AppContext -Options $Options -Configuration $configuration -Paths $Paths -EntryScript 'doctor'
    }
    catch {
        Write-Ui $_.Exception.Message -Style Error
        return $script:ExitConfiguration
    }
    $active = Get-ActiveProfile -App $app
    $directory = Get-ProfileConfigDirectory -ProfileDefinition $active
    if (-not $directory) { $directory = '(Claude Code default location)' }
    Write-Ui "Profile:           $($active.Name) [$($active.Mode)]"
    Write-Ui "Claude config:     $directory"
    if ($active.RemoveEnvironment.Count -gt 0) {
        Write-Ui "Removed variables: $($active.RemoveEnvironment -join ', ')"
    }

    $claude = Find-ClaudeExecutable -ConfiguredPath $configuration.ClaudePath
    if ($claude) {
        $environment = Get-AppEnvironment -App $app
        $version = Get-ClaudeVersion -ClaudePath $claude -Environment $environment
        if (-not $version) { $version = 'unknown'; $problems++ }
        Write-Ui "Claude Code:       $version  $claude"
        $list = Get-ClaudeSessions -ClaudePath $claude -Environment $environment
        if ($list.Available) { Write-Ui "Session listing:   available ($(@($list.Sessions).Count) sessions)" }
        else { Write-Ui "Session listing:   unavailable ($($list.Reason)); the menu still works without it"; $problems++ }
    }
    else {
        Write-Ui 'Claude Code:       not found'
        $problems++
    }
    $terminal = Find-WindowsTerminal
    if ($terminal) { Write-Ui 'Windows Terminal:  found (new sessions open as tabs)' }
    else { Write-Ui 'Windows Terminal:  not found (new sessions open as separate windows)' }

    if ($problems -gt 0) { return $script:ExitUnavailable }
    return 0
}

function Invoke-Moorkeep {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [AllowEmptyCollection()][AllowEmptyString()][string[]]$ArgumentList = @(),
        [Parameter(Mandatory = $true)][string]$EntryScript
    )

    try { $options = ConvertFrom-LauncherArgument -ArgumentList $ArgumentList }
    catch {
        Write-Ui $_.Exception.Message -Style Error
        return $script:ExitUsage
    }

    if ($options.Command -eq 'version') {
        Write-Ui (Get-MoorkeepVersion)
        return 0
    }
    if ($options.Command -eq 'help') {
        foreach ($line in Get-UsageText) { Write-Ui $line }
        return 0
    }

    $paths = Get-MoorkeepPaths
    if ($options.LauncherConfig) { $paths.ConfigFile = $options.LauncherConfig }
    if ($options.LauncherState) { $paths.StateFile = Join-Path $options.LauncherState 'state.json' }

    if ($options.Command -eq 'exec' -and $env:MOORKEEP_FROM_CMD -eq '1') {
        # cmd.exe re-reads batch arguments: text containing & | % or quotes can run
        # commands or arrive altered. Refuse, so no script ever depends on this path.
        $installRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $EntryScript))
        Write-Ui "exec is not available through moorkeep.cmd because cmd.exe cannot forward arguments safely. Use PowerShell: & '$(Join-Path $installRoot 'moorkeep.ps1')' exec <claude arguments>" -Style Error
        return $script:ExitUsage
    }

    if ($options.Command -eq 'doctor') { return Invoke-Doctor -Options $options -Paths $paths }

    try {
        $configuration = Read-MoorkeepConfiguration -Path $paths.ConfigFile
        $app = New-AppContext -Options $options -Configuration $configuration -Paths $paths -EntryScript $EntryScript
    }
    catch {
        Write-Ui $_.Exception.Message -Style Error
        return $script:ExitConfiguration
    }

    $current = (Get-Location).ProviderPath

    if ($options.Command -eq 'exec') {
        $claude = Find-ClaudeExecutable -ConfiguredPath $configuration.ClaudePath
        if (-not $claude) {
            Write-Ui $app.Text.ClaudeNotFound -Style Error
            return $script:ExitUnavailable
        }
        try {
            $startInfo = New-ProcessStartDefinition -FilePath $claude -ArgumentList $options.PassThrough -WorkingDirectory $current
            return Invoke-ConsoleProcess -StartInfo $startInfo -Environment (Get-AppEnvironment -App $app)
        }
        catch {
            Write-Ui ($app.Text.RunFailed -f $_.Exception.Message) -Style Error
            return $script:ExitUnavailable
        }
    }

    $requested = $null
    if ($options.Directory) {
        $resolved = Resolve-WorkspaceDirectory -InputText $options.Directory -BaseDirectory $current
        if (-not $resolved.Success) {
            Write-Ui ($app.Text.FolderNotFound -f $options.Directory) -Style Error
        }
        else { $requested = $resolved.Path }
    }
    $installRoot = Split-Path -Parent $EntryScript
    $neutral = @($env:USERPROFILE, $env:SystemRoot, [Environment]::SystemDirectory, $installRoot)
    $configDirectory = Get-ProfileConfigDirectory -ProfileDefinition (Get-ActiveProfile -App $app)
    if ($configDirectory) { $neutral += $configDirectory }
    $app.Directory = Get-InitialDirectory -Requested $requested -UseCurrent:$options.UseCurrent -CurrentDirectory $current `
        -NeutralDirectories $neutral -Recent @(Get-RecentDirectory -StateFile $paths.StateFile -ProfileName $app.StateKey) `
        -HomeDirectory $env:USERPROFILE

    return Start-MoorkeepMenu -App $app
}
