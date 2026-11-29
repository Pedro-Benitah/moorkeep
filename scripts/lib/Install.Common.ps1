# Shared by Install, Update, Rollback and Uninstall. Everything these scripts delete
# must live inside a folder that carries the Moorkeep marker file.

$script:MarkerName = '.moorkeep-install'
$script:ManifestName = 'files.sha256'
$script:RecordName = 'install.json'
$script:VersionPattern = '^\d+\.\d+\.\d+\z'

function Get-DefaultInstallRoot {
    return Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Programs\Moorkeep'
}

function Resolve-FullPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    $full = [System.IO.Path]::GetFullPath($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path))
    if ($full.Length -gt 3) { $full = $full.TrimEnd('\') }
    return $full
}

function Test-PathWithin {
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)][string]$Parent)
    $child = $Path.TrimEnd('\') + '\'
    return $child.StartsWith($Parent.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)
}

function Assert-SafeInstallRoot {
    param(
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        # Claude Code configuration folders: nothing may be installed inside them.
        [string[]]$ProtectedDirectory = @()
    )

    if ($InstallRoot -match '[%!"&|<>^]') {
        throw "The install folder cannot contain % ! `" & | < > ^ : $InstallRoot"
    }
    $forbidden = @(
        $env:SystemDrive + '\', $env:SystemRoot, $env:ProgramFiles, $env:USERPROFILE, $env:LOCALAPPDATA, $env:APPDATA,
        [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('MyDocuments')
    )
    foreach ($item in $forbidden) {
        if ($item -and [string]::Equals($item.TrimEnd('\'), $InstallRoot.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to use '$InstallRoot' as the install folder. Choose a folder dedicated to Moorkeep."
        }
    }
    $claudeFolders = @((Join-Path $env:USERPROFILE '.claude'), $env:CLAUDE_CONFIG_DIR) + @($ProtectedDirectory)
    foreach ($item in $claudeFolders) {
        if ($item -and (Test-PathWithin -Path $InstallRoot -Parent $item)) {
            throw "Refusing to use '$InstallRoot' as the install folder: it is inside the Claude Code configuration folder '$item'."
        }
    }
    foreach ($name in 'versions', 'backups') {
        $inner = Join-Path $InstallRoot $name
        if ((Test-Path -LiteralPath $inner) -and ((Get-Item -LiteralPath $inner -Force).Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
            throw "'$inner' is a junction or symbolic link. Remove the link by hand first."
        }
    }
    if (Test-Path -LiteralPath $InstallRoot) {
        $marker = Join-Path $InstallRoot $script:MarkerName
        if (-not (Test-Path -LiteralPath $marker) -and @(Get-ChildItem -LiteralPath $InstallRoot -Force).Count -gt 0) {
            throw "'$InstallRoot' is not empty and was not created by Moorkeep."
        }
    }
}

function Assert-MoorkeepRoot {
    param([Parameter(Mandatory = $true)][string]$InstallRoot)
    if (-not (Test-Path -LiteralPath (Join-Path $InstallRoot $script:MarkerName) -PathType Leaf)) {
        throw "No Moorkeep installation found at '$InstallRoot' (marker file missing)."
    }
}

function Test-ContainsReparsePoint {
    # Walks without following links. Recursive deletion in Windows PowerShell can
    # follow a junction and delete the files it points to.
    param([Parameter(Mandatory = $true)][string]$Path)

    $item = Get-Item -LiteralPath $Path -Force
    if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return $true }
    if (-not $item.PSIsContainer) { return $false }
    foreach ($child in Get-ChildItem -LiteralPath $Path -Force) {
        if (Test-ContainsReparsePoint -Path $child.FullName) { return $true }
    }
    return $false
}

function Remove-OwnedDirectory {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Callers gate every change with ShouldProcess.')]
    param(
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [Parameter(Mandatory = $true)][string]$Path
    )
    Assert-MoorkeepRoot -InstallRoot $InstallRoot
    $full = Resolve-FullPath -Path $Path
    if (-not $full.StartsWith($InstallRoot.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to delete '$full': it is outside '$InstallRoot'."
    }
    if (-not (Test-Path -LiteralPath $full)) { return }
    # Every folder between the install root and the target must be a real folder.
    $ancestor = Split-Path -Parent $full
    while ($ancestor -and $ancestor.Length -gt $InstallRoot.TrimEnd('\').Length) {
        if ((Get-Item -LiteralPath $ancestor -Force).Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
            throw "Refusing to delete '$full': '$ancestor' is a junction or symbolic link."
        }
        $ancestor = Split-Path -Parent $ancestor
    }
    if (Test-ContainsReparsePoint -Path $full) {
        throw "Refusing to delete '$full': it contains a junction or symbolic link. Remove the link by hand first."
    }
    [System.IO.Directory]::Delete($full, $true)
}

function Get-Sha256 {
    # Not Get-FileHash: in Windows PowerShell 5.1 it is a script function that inherits
    # -WhatIf, stops resolving the path and breaks every preview that verifies files.
    param([Parameter(Mandatory = $true)][string]$Path)

    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $algorithm = [System.Security.Cryptography.SHA256]::Create()
        try { return [System.BitConverter]::ToString($algorithm.ComputeHash($stream)).Replace('-', '').ToLowerInvariant() }
        finally { $algorithm.Dispose() }
    }
    finally { $stream.Dispose() }
}

function Get-FileManifest {
    # "<sha256>  <relative/path>" lines, sorted, excluding the manifest itself.
    param([Parameter(Mandatory = $true)][string]$Directory)

    $base = (Resolve-FullPath -Path $Directory) + '\'
    $lines = foreach ($file in Get-ChildItem -LiteralPath $Directory -Recurse -File -Force) {
        $relative = $file.FullName.Substring($base.Length).Replace('\', '/')
        if ($relative -ne $script:ManifestName) {
            '{0}  {1}' -f (Get-Sha256 -Path $file.FullName), $relative
        }
    }
    return @($lines | Sort-Object { $_.Substring(66) })
}

function Test-FileManifest {
    # True when the folder matches its manifest exactly: nothing changed, missing or added.
    param([Parameter(Mandatory = $true)][string]$Directory)

    $manifest = Join-Path $Directory $script:ManifestName
    if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) { return $false }
    $expected = @([System.IO.File]::ReadAllLines($manifest) | Where-Object { $_ })
    $actual = @(Get-FileManifest -Directory $Directory)
    return (($expected -join "`n") -ceq ($actual -join "`n"))
}

function Set-TextFile {
    # Write to a temporary file, then swap it in, so readers never see half a file.
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Callers gate every change with ShouldProcess.')]
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content,
        [System.Text.Encoding]$Encoding = (New-Object System.Text.UTF8Encoding($false)))

    $temporary = "$Path.$([Guid]::NewGuid().ToString('N')).tmp"
    try {
        [System.IO.File]::WriteAllText($temporary, $Content, $Encoding)
        if ([System.IO.File]::Exists($Path)) { [System.IO.File]::Replace($temporary, $Path, [NullString]::Value) }
        else { [System.IO.File]::Move($temporary, $Path) }
    }
    finally {
        if ([System.IO.File]::Exists($temporary)) { [System.IO.File]::Delete($temporary) }
    }
}

function Get-PointerVersion {
    param([Parameter(Mandatory = $true)][string]$InstallRoot, [ValidateSet('current', 'previous')][string]$Name = 'current')

    $path = Join-Path $InstallRoot "$Name.txt"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    $value = ([System.IO.File]::ReadAllText($path)).Trim()
    if ($value -notmatch $script:VersionPattern) { return $null }
    return $value
}

function Set-PointerVersion {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Callers gate every change with ShouldProcess.')]
    param([Parameter(Mandatory = $true)][string]$InstallRoot, [ValidateSet('current', 'previous')][string]$Name,
        [Parameter(Mandatory = $true)][string]$Version)

    if ($Version -notmatch $script:VersionPattern) { throw "Invalid version '$Version'." }
    Set-TextFile -Path (Join-Path $InstallRoot "$Name.txt") -Content "$Version`r`n" -Encoding (New-Object System.Text.ASCIIEncoding)
}

function Test-VersionDirectory {
    # Starts the version the same way the shim does and checks what it reports.
    param([Parameter(Mandatory = $true)][string]$Directory, [Parameter(Mandatory = $true)][string]$Version)

    $entry = Join-Path $Directory 'moorkeep.ps1'
    if (-not (Test-Path -LiteralPath $entry -PathType Leaf)) { return $false }
    $powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $savedModulePath = $env:PSModulePath
    try {
        $env:PSModulePath = ''
        $result = Invoke-VersionProbe -FilePath $powershell -ArgumentList '-NoLogo', '-NoProfile', '-ExecutionPolicy', 'RemoteSigned', '-File', $entry, 'version'
    }
    finally { $env:PSModulePath = $savedModulePath }
    return ($result.ExitCode -eq 0 -and $result.Output -eq $Version)
}

function Invoke-VersionProbe {
    # With ErrorActionPreference=Stop, Windows PowerShell turns anything a native
    # program writes to stderr into a terminating error, which would skip cleanup.
    param([Parameter(Mandatory = $true)][string]$FilePath, [Parameter(Mandatory = $true)][string[]]$ArgumentList)

    $ErrorActionPreference = 'Continue'
    $output = & $FilePath @ArgumentList 2>&1
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = (@($output | ForEach-Object { [string]$_ }) -join "`n").Trim() }
}

function Get-InstallRecord {
    # The record decides which files get overwritten later, so it is validated: only
    # .lnk paths, and backups only from this installation's backups folder.
    param([Parameter(Mandatory = $true)][string]$InstallRoot)

    $path = Join-Path $InstallRoot $script:RecordName
    $result = [pscustomobject]@{ shortcuts = @(); damaged = $false }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $result }
    try {
        $data = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($path)) -ErrorAction Stop
        $backups = Join-Path $InstallRoot 'backups'
        foreach ($item in @($data.shortcuts)) {
            if (-not $item) { continue }
            $link = [System.IO.Path]::GetFullPath([string]$item.path)
            $backup = [string]$item.backup
            if ($backup) { $backup = [System.IO.Path]::GetFullPath($backup) }
            if ([System.IO.Path]::GetExtension($link) -ne '.lnk' -or
                ($backup -and ([System.IO.Path]::GetExtension($backup) -ne '.lnk' -or -not (Test-PathWithin -Path $backup -Parent $backups)))) {
                Write-Warning "Ignoring an unexpected entry in $($script:RecordName)."
                $result.damaged = $true
                continue
            }
            $result.shortcuts += [pscustomobject]@{ path = $link; backup = $backup }
        }
    }
    catch {
        Write-Warning "$($script:RecordName) is unreadable; shortcuts will not be touched. $($_.Exception.Message)"
        $result.damaged = $true
    }
    return $result
}

function Save-InstallRecord {
    param([Parameter(Mandatory = $true)][string]$InstallRoot, [Parameter(Mandatory = $true)]$Record)

    $json = [ordered]@{ schemaVersion = 1; shortcuts = @($Record.shortcuts) } | ConvertTo-Json -Depth 4
    Set-TextFile -Path (Join-Path $InstallRoot $script:RecordName) -Content $json
}

function Get-ShortcutTarget {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $shell = New-Object -ComObject WScript.Shell
    try { return $shell.CreateShortcut($Path).TargetPath }
    finally { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
}

function Set-LauncherShortcut {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Callers gate every change with ShouldProcess.')]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Target,
        [AllowEmptyString()][string]$Arguments = '',
        [string]$Icon,
        [string]$Description = 'Moorkeep: a persistent console for Claude Code sessions'
    )

    $shell = New-Object -ComObject WScript.Shell
    try {
        $shortcut = $shell.CreateShortcut($Path)
        $shortcut.TargetPath = $Target
        $shortcut.Arguments = $Arguments
        $shortcut.WorkingDirectory = $env:USERPROFILE
        $shortcut.Description = $Description
        if ($Icon) { $shortcut.IconLocation = $Icon }
        $shortcut.Save()
    }
    finally { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
}
