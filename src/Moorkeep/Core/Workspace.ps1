# Working folders and the per-profile list of recent folders.

$script:MaxRecentDirectories = 9

function Test-SameDirectory {
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowNull()][string]$First, [AllowNull()][string]$Second)

    if (-not $First -or -not $Second) { return $false }
    return [string]::Equals($First.TrimEnd('\', '/'), $Second.TrimEnd('\', '/'), [StringComparison]::OrdinalIgnoreCase)
}

function Resolve-WorkspaceDirectory {
    # Accepts typed, pasted or drag-and-dropped paths. Never creates anything.
    [CmdletBinding()]
    param(
        [AllowNull()][AllowEmptyString()][string]$InputText,
        [Parameter(Mandatory = $true)][string]$BaseDirectory
    )

    $failure = [pscustomobject]@{ Success = $false; Path = $null; Candidate = $InputText }
    if ($null -eq $InputText) { return $failure }
    $text = $InputText.Trim()
    if ($text.StartsWith('& ')) { $text = $text.Substring(2).Trim() }  # PowerShell-style drop
    if ($text.Length -ge 2 -and (($text.StartsWith('"') -and $text.EndsWith('"')) -or ($text.StartsWith("'") -and $text.EndsWith("'")))) {
        $text = $text.Substring(1, $text.Length - 2)
    }
    if (-not $text) { return $failure }
    if ($text -eq '~' -or $text -match '^~[\\/]') { $text = $env:USERPROFILE + $text.Substring(1) }

    try {
        # Try the text as typed first: a folder may legitimately contain %NAME%.
        foreach ($candidate in @($text, [Environment]::ExpandEnvironmentVariables($text))) {
            $full = $candidate
            if (-not (Test-FullyQualifiedPath -Path $full)) {
                if ($full -match '^[A-Za-z]:' -or $full -match '::') { continue }
                $full = [System.IO.Path]::Combine($BaseDirectory, $full)
            }
            $full = [System.IO.Path]::GetFullPath($full)
            if ([System.IO.Directory]::Exists($full)) {
                if ($full.Length -gt 3) { $full = $full.TrimEnd('\') }
                return [pscustomobject]@{ Success = $true; Path = $full; Candidate = $InputText }
            }
        }
    }
    catch {
        Write-Verbose "Unusable path '$InputText': $($_.Exception.Message)"
    }
    return $failure
}

function Read-LauncherState {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory = $true)][string]$StateFile)

    $state = @{}
    try {
        if (Test-Path -LiteralPath $StateFile -PathType Leaf) {
            $data = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($StateFile, [System.Text.Encoding]::UTF8)) -ErrorAction Stop
            $profiles = Get-JsonProperty -Object $data -Name 'profiles'
            if ($null -ne $profiles) {
                foreach ($property in $profiles.PSObject.Properties) {
                    $state[$property.Name] = @(@(Get-JsonProperty -Object $property.Value -Name 'recent') | Where-Object { $_ -is [string] })
                }
            }
        }
    }
    catch {
        # Recent folders are a convenience; a damaged file never blocks the launcher.
        Write-Verbose "Ignoring unreadable state file: $($_.Exception.Message)"
    }
    return $state
}

function Get-RecentDirectory {
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory = $true)][string]$StateFile,
        [Parameter(Mandatory = $true)][string]$ProfileName
    )

    $state = Read-LauncherState -StateFile $StateFile
    if (-not $state.ContainsKey($ProfileName)) { return }
    foreach ($directory in $state[$ProfileName]) {
        if ([System.IO.Directory]::Exists($directory)) { $directory }
    }
}

function Add-RecentDirectory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$StateFile,
        [Parameter(Mandatory = $true)][string]$ProfileName,
        [Parameter(Mandatory = $true)][string]$Directory
    )

    try {
        $state = Read-LauncherState -StateFile $StateFile
        $list = New-Object System.Collections.ArrayList
        [void]$list.Add($Directory)
        if ($state.ContainsKey($ProfileName)) {
            foreach ($existing in $state[$ProfileName]) {
                if ($list.Count -lt $script:MaxRecentDirectories -and -not (Test-SameDirectory -First $existing -Second $Directory)) {
                    [void]$list.Add($existing)
                }
            }
        }
        $state[$ProfileName] = @($list.ToArray())

        $profiles = [ordered]@{}
        foreach ($name in ($state.Keys | Sort-Object)) { $profiles[$name] = @{ recent = @($state[$name]) } }
        $json = [ordered]@{ schemaVersion = 1; profiles = $profiles } | ConvertTo-Json -Depth 5
        Write-FileAtomically -Path $StateFile -Content $json
    }
    catch {
        Write-Verbose "Could not save recent folders: $($_.Exception.Message)"
    }
}

function Write-FileAtomically {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content
    )

    $parent = Split-Path -Parent $Path
    if ($parent -and -not [System.IO.Directory]::Exists($parent)) { [void][System.IO.Directory]::CreateDirectory($parent) }
    $temporary = "$Path.$([Guid]::NewGuid().ToString('N')).tmp"
    try {
        [System.IO.File]::WriteAllText($temporary, $Content, (New-Object System.Text.UTF8Encoding($false)))
        if ([System.IO.File]::Exists($Path)) {
            [System.IO.File]::Replace($temporary, $Path, [NullString]::Value)
        }
        else {
            [System.IO.File]::Move($temporary, $Path)
        }
    }
    finally {
        if ([System.IO.File]::Exists($temporary)) { [System.IO.File]::Delete($temporary) }
    }
}

function Get-InitialDirectory {
    # Explicit folder > current folder (when meaningful) > last used > home.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()][string]$Requested,
        [switch]$UseCurrent,
        [Parameter(Mandatory = $true)][string]$CurrentDirectory,
        [string[]]$NeutralDirectories = @(),
        [string[]]$Recent = @(),
        [Parameter(Mandatory = $true)][string]$HomeDirectory
    )

    if ($Requested) { return $Requested }
    if ($UseCurrent) { return $CurrentDirectory }
    $isNeutral = $false
    foreach ($neutral in $NeutralDirectories) {
        if (Test-SameDirectory -First $CurrentDirectory -Second $neutral) { $isNeutral = $true }
    }
    if (-not $isNeutral) { return $CurrentDirectory }
    if (@($Recent).Count -gt 0) { return @($Recent)[0] }
    return $HomeDirectory
}
