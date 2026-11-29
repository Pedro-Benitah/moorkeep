# Launcher configuration and profiles. A profile only describes which environment
# the claude child process receives. Moorkeep never reads or writes anything inside
# a Claude Code configuration directory.

$script:ConfigSchemaVersion = 1
$script:ProfileNamePattern = '^[A-Za-z0-9][A-Za-z0-9_-]{0,31}\z'
$script:RemovableVariablePattern = '^(ANTHROPIC|CLAUDE)_[A-Z0-9_]+\z'

function Get-MoorkeepPaths {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Returns a set of paths.')]
    param()

    $configFile = $env:MOORKEEP_CONFIG
    if (-not $configFile) {
        $configFile = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Moorkeep\config.json'
    }
    $stateDirectory = $env:MOORKEEP_STATE_DIR
    if (-not $stateDirectory) {
        $stateDirectory = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Moorkeep'
    }
    return [pscustomobject]@{
        ConfigFile = $configFile
        StateFile  = Join-Path $stateDirectory 'state.json'
    }
}

function Get-JsonProperty {
    [CmdletBinding()]
    param($Object, [Parameter(Mandatory = $true)][string]$Name)

    if ($null -eq $Object) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Assert-KnownProperty {
    [CmdletBinding()]
    param($Object, [string[]]$Allowed, [string]$Context)

    foreach ($property in $Object.PSObject.Properties) {
        if ($Allowed -cnotcontains $property.Name) {
            throw "Unknown setting '$($property.Name)' in $Context. Allowed: $($Allowed -join ', ')."
        }
    }
}

function Resolve-ProfileDirectory {
    # Expands %VARIABLES% and a leading ~, and requires an absolute path.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][string]$Value,
        [string]$Context = 'configDir'
    )

    $expanded = $Value.Trim()
    if ($expanded -eq '~' -or $expanded -match '^~[\\/]') {
        $expanded = $env:USERPROFILE + $expanded.Substring(1)
    }
    $expanded = [Environment]::ExpandEnvironmentVariables($expanded)
    if ($expanded -match '%' -or -not (Test-FullyQualifiedPath -Path $expanded) -or $expanded -match '[\p{Cc}"<>|*?]') {
        throw "Invalid ${Context}: '$Value' must resolve to an absolute folder path."
    }
    if ($expanded.Length -gt 3) { $expanded = $expanded.TrimEnd('\', '/') }
    return $expanded
}

function ConvertTo-ProfileDefinition {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        $Data
    )

    if ($Name -notmatch $script:ProfileNamePattern) {
        throw "Invalid profile name '$Name'. Use 1-32 letters, digits, '-' or '_'."
    }
    if ($Data -isnot [System.Management.Automation.PSCustomObject]) {
        throw "Profile '$Name' must be a JSON object."
    }
    Assert-KnownProperty -Object $Data -Allowed @('configDir', 'removeEnvironment') -Context "profile '$Name'"

    $mode = 'inherit'
    $directory = $null
    $configDir = Get-JsonProperty -Object $Data -Name 'configDir'
    if ($null -ne $configDir) {
        if ($configDir -isnot [string]) { throw "configDir of profile '$Name' must be a string or null." }
        if ($configDir -ceq 'default') {
            $mode = 'default'
        }
        else {
            $mode = 'directory'
            $directory = Resolve-ProfileDirectory -Value $configDir -Context "configDir of profile '$Name'"
        }
    }

    $remove = @()
    $removeValue = Get-JsonProperty -Object $Data -Name 'removeEnvironment'
    if ($null -ne $removeValue) {
        foreach ($variable in @($removeValue)) {
            if ($variable -isnot [string] -or $variable -cnotmatch $script:RemovableVariablePattern -or $variable -eq 'CLAUDE_CONFIG_DIR') {
                throw "removeEnvironment of profile '$Name' only accepts ANTHROPIC_* or CLAUDE_* names (use configDir for CLAUDE_CONFIG_DIR)."
            }
            $remove += $variable
        }
    }

    return [pscustomobject]@{
        Name              = $Name
        Mode              = $mode
        Directory         = $directory
        RemoveEnvironment = @($remove)
    }
}

function Get-DefaultConfiguration {
    $profiles = [ordered]@{
        default = [pscustomobject]@{ Name = 'default'; Mode = 'inherit'; Directory = $null; RemoveEnvironment = @() }
    }
    return [pscustomobject]@{
        DefaultProfile               = 'default'
        Profiles                     = $profiles
        OpenAgentViewAfterBackground = $true
        ClaudePath                   = $null
        Language                     = 'auto'
        Source                       = $null
    }
}

function Read-MoorkeepConfiguration {
    # A missing file means built-in defaults. A broken file is an error: silently
    # falling back could start claude with a different profile than intended.
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    $configuration = Get-DefaultConfiguration
    if (-not (Test-Path -LiteralPath $Path)) { return $configuration }

    try {
        $text = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
        $data = ConvertFrom-Json -InputObject $text -ErrorAction Stop
    }
    catch {
        throw "The configuration file '$Path' is not valid JSON: $($_.Exception.Message)"
    }

    try {
        if ($data -isnot [System.Management.Automation.PSCustomObject]) { throw 'The top level must be a JSON object.' }
        Assert-KnownProperty -Object $data -Context 'the configuration' -Allowed @(
            'schemaVersion', 'defaultProfile', 'profiles', 'openAgentViewAfterBackground', 'claudePath', 'language')

        $schema = Get-JsonProperty -Object $data -Name 'schemaVersion'
        if ($schema -ne $script:ConfigSchemaVersion) {
            throw "Unsupported schemaVersion '$schema'. This version of Moorkeep reads schemaVersion $($script:ConfigSchemaVersion)."
        }

        $profilesData = Get-JsonProperty -Object $data -Name 'profiles'
        if ($null -ne $profilesData) {
            if ($profilesData -isnot [System.Management.Automation.PSCustomObject]) { throw "'profiles' must be a JSON object." }
            $profiles = [ordered]@{}
            foreach ($property in $profilesData.PSObject.Properties) {
                $profiles[$property.Name] = ConvertTo-ProfileDefinition -Name $property.Name -Data $property.Value
            }
            if ($profiles.Count -eq 0) { throw "'profiles' must define at least one profile." }
            $configuration.Profiles = $profiles
            $configuration.DefaultProfile = @($profiles.Keys)[0]
        }

        $defaultProfile = Get-JsonProperty -Object $data -Name 'defaultProfile'
        if ($null -ne $defaultProfile) {
            if (-not $configuration.Profiles.Contains([string]$defaultProfile)) {
                throw "defaultProfile '$defaultProfile' is not defined in 'profiles'."
            }
            $configuration.DefaultProfile = [string]$defaultProfile
        }

        $openAfter = Get-JsonProperty -Object $data -Name 'openAgentViewAfterBackground'
        if ($null -ne $openAfter) {
            if ($openAfter -isnot [bool]) { throw 'openAgentViewAfterBackground must be true or false.' }
            $configuration.OpenAgentViewAfterBackground = $openAfter
        }

        $claudePath = Get-JsonProperty -Object $data -Name 'claudePath'
        if ($null -ne $claudePath) {
            $resolved = Resolve-ProfileDirectory -Value ([string]$claudePath) -Context 'claudePath'
            if ($resolved -notmatch '\.(exe|cmd|bat)$') { throw 'claudePath must point to a .exe, .cmd or .bat file.' }
            $configuration.ClaudePath = $resolved
        }

        $language = Get-JsonProperty -Object $data -Name 'language'
        if ($null -ne $language) {
            if (@('auto', 'en', 'pt-BR') -cnotcontains $language) { throw "language must be 'auto', 'en' or 'pt-BR'." }
            $configuration.Language = $language
        }
    }
    catch {
        throw "Invalid configuration '$Path': $($_.Exception.Message)"
    }

    $configuration.Source = $Path
    return $configuration
}

function Get-ProfileEnvironment {
    # Environment changes for every child process started under a profile.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory = $true)]$ProfileDefinition,
        # PowerShell children keep the clean PSModulePath; only claude gets the original back.
        [switch]$ForPowerShellChild
    )

    $changes = @{}
    foreach ($variable in $ProfileDefinition.RemoveEnvironment) { $changes[$variable] = $null }
    switch ($ProfileDefinition.Mode) {
        'default' { $changes['CLAUDE_CONFIG_DIR'] = $null }
        'directory' { $changes['CLAUDE_CONFIG_DIR'] = $ProfileDefinition.Directory }
    }

    # The shim starts PowerShell with a process-scoped execution policy, which
    # PowerShell exports to children. Give them back the caller's original value.
    if ($env:MOORKEEP_SHIM -eq '1') {
        $original = $env:MOORKEEP_PREVIOUS_PSEP
        if ($original) { $changes['PSExecutionPolicyPreference'] = $original }
        else { $changes['PSExecutionPolicyPreference'] = $null }
        if (-not $ForPowerShellChild) {
            if ($env:MOORKEEP_PREVIOUS_PSMODULEPATH) { $changes['PSModulePath'] = $env:MOORKEEP_PREVIOUS_PSMODULEPATH }
            $changes['MOORKEEP_PREVIOUS_PSMODULEPATH'] = $null
        }
        $changes['MOORKEEP_FROM_CMD'] = $null
        $changes['MOORKEEP_SHIM'] = $null
        $changes['MOORKEEP_PREVIOUS_PSEP'] = $null
    }
    return $changes
}

function Get-ProfileConfigDirectory {
    # The configuration directory claude will use under this profile ($null means
    # the Claude Code default location).
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)]$ProfileDefinition)

    switch ($ProfileDefinition.Mode) {
        'directory' { return $ProfileDefinition.Directory }
        'default' { return $null }
        default {
            if ($env:CLAUDE_CONFIG_DIR) { return $env:CLAUDE_CONFIG_DIR }
            return $null
        }
    }
}
