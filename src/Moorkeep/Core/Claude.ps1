# Integration with the official Claude Code CLI. Only documented commands and flags
# are used: --version, agents, agents --json [--all], attach, --continue, --resume.

function Find-ClaudeExecutable {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()][string]$ConfiguredPath,
        [AllowEmptyString()][string]$PathValue = $env:PATH,
        [string]$HomeDirectory = $env:USERPROFILE
    )

    if ($ConfiguredPath) {
        # An explicit setting is never replaced by a different binary.
        if (Test-Path -LiteralPath $ConfiguredPath -PathType Leaf) { return $ConfiguredPath }
        return $null
    }
    $found = Find-ProgramOnPath -Name 'claude.exe', 'claude.cmd', 'claude.bat' -PathValue $PathValue
    if ($found) { return $found }
    if ($HomeDirectory) {
        $native = [System.IO.Path]::Combine($HomeDirectory, '.local\bin\claude.exe')
        if (Test-Path -LiteralPath $native -PathType Leaf) { return $native }
    }
    return $null
}

function Invoke-ClaudeQuery {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ClaudePath,
        [Parameter(Mandatory = $true)][string[]]$ArgumentList,
        [hashtable]$Environment = @{},
        [int]$TimeoutMilliseconds = 10000
    )

    # Queries run next to claude itself, never in the user's project folder, so files
    # planted in a project cannot influence a query that runs just by opening the menu.
    $startInfo = New-ProcessStartDefinition -FilePath $ClaudePath -ArgumentList $ArgumentList -WorkingDirectory (Split-Path -Parent $ClaudePath)
    return Invoke-CapturedProcess -StartInfo $startInfo -Environment $Environment -TimeoutMilliseconds $TimeoutMilliseconds
}

function Get-ClaudeVersion {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][string]$ClaudePath,
        [hashtable]$Environment = @{}
    )

    try {
        $result = Invoke-ClaudeQuery -ClaudePath $ClaudePath -ArgumentList '--version' -Environment $Environment
    }
    catch {
        Write-Verbose "claude --version failed: $($_.Exception.Message)"
        return $null
    }
    if ($result.ExitCode -eq 0 -and $result.Output -match '(\d+\.\d+\.\d+)') { return $Matches[1] }
    return $null
}

function ConvertFrom-SessionJson {
    # Turns the output of "claude agents --json" into sanitized records.
    # Returns $null when the output is not the expected JSON array.
    [CmdletBinding()]
    [OutputType([object[]])]
    param([AllowNull()][AllowEmptyString()][string]$Text)

    if (-not $Text) { return $null }
    $trimmed = $Text.Trim()
    if (-not $trimmed.StartsWith('[') -or -not $trimmed.EndsWith(']')) { return $null }
    try { $data = ConvertFrom-Json -InputObject $trimmed -ErrorAction Stop }
    catch { return $null }

    $sessions = New-Object System.Collections.ArrayList
    foreach ($item in @($data)) {
        if ($item -isnot [System.Management.Automation.PSCustomObject]) { continue }
        $id = [string](Get-JsonProperty -Object $item -Name 'id')
        $startedAt = 0.0
        $startedRaw = Get-JsonProperty -Object $item -Name 'startedAt'
        if ($null -ne $startedRaw) { [void][double]::TryParse([string]$startedRaw, [ref]$startedAt) }
        $state = [string](Get-JsonProperty -Object $item -Name 'state')
        if (-not $state) { $state = [string](Get-JsonProperty -Object $item -Name 'status') }
        # The id is later passed to "claude attach": accept only a safe shape.
        if ($id -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,63}\z') { $id = '' }
        [void]$sessions.Add([pscustomobject]@{
                Id        = $id
                Kind      = ConvertTo-DisplayText (Get-JsonProperty -Object $item -Name 'kind')
                Name      = ConvertTo-DisplayText (Get-JsonProperty -Object $item -Name 'name')
                Directory = [string](Get-JsonProperty -Object $item -Name 'cwd')
                State     = ConvertTo-DisplayText $state
                IsRunning = [bool](Get-JsonProperty -Object $item -Name 'pid')
                StartedAt = $startedAt
            })
    }
    return , ($sessions.ToArray())
}

function Get-ClaudeSessions {
    # Capability detection and listing in one call. Any failure is reported as
    # "listing unavailable"; the rest of the launcher keeps working.
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Returns the session list.')]
    param(
        [AllowNull()][string]$ClaudePath,
        [hashtable]$Environment = @{},
        [int]$TimeoutMilliseconds = 8000
    )

    $unavailable = [pscustomobject]@{ Available = $false; Sessions = @(); Reason = 'missing' }
    if (-not $ClaudePath) { return $unavailable }

    foreach ($argumentList in @(, @('agents', '--json', '--all')) + @(, @('agents', '--json'))) {
        try {
            $result = Invoke-ClaudeQuery -ClaudePath $ClaudePath -ArgumentList $argumentList -Environment $Environment -TimeoutMilliseconds $TimeoutMilliseconds
        }
        catch {
            $unavailable.Reason = 'error'
            return $unavailable
        }
        if ($result.TimedOut) {
            $unavailable.Reason = 'timeout'
            return $unavailable
        }
        if ($result.ExitCode -ne 0) { continue }
        $sessions = ConvertFrom-SessionJson -Text $result.Output
        if ($null -ne $sessions) {
            return [pscustomobject]@{ Available = $true; Sessions = @($sessions); Reason = $null }
        }
    }
    $unavailable.Reason = 'unsupported'
    return $unavailable
}

function Select-NewBackgroundSession {
    # Background sessions of this folder that did not exist before a foreground run.
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][object[]]$Before = @(),
        [AllowEmptyCollection()][object[]]$After = @(),
        [Parameter(Mandatory = $true)][string]$Directory
    )

    $known = @{}
    foreach ($session in $Before) {
        if ($session.Kind -eq 'background' -and $session.Id) { $known[$session.Id] = $true }
    }
    foreach ($session in $After) {
        if ($session.Kind -eq 'background' -and $session.Id -and -not $known.ContainsKey($session.Id) -and
            (Test-SameDirectory -First $session.Directory -Second $Directory)) {
            $session
        }
    }
}

function Test-RecentBackgroundMove {
    # After /bg the CLI exits at once, so the background copy is only seconds old.
    # After the left-arrow shortcut the user stays inside the native agent view and
    # leaves later. The age tells the two apart. If startedAt is missing, the
    # answer is "not recent" and Moorkeep only prints a notice.
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][double]$NowMilliseconds,
        [double]$WindowMilliseconds = 15000
    )

    if ($Session.StartedAt -le 0) { return $false }
    $age = $NowMilliseconds - $Session.StartedAt
    return ($age -ge -2000 -and $age -le $WindowMilliseconds)
}
