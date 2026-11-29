<#
.SYNOPSIS
    Installs or upgrades Moorkeep for the current user. No administrator rights.
.DESCRIPTION
    Copies this package to <InstallRoot>\versions\<version>, verifies that it
    starts, and only then points the launcher at it. It never touches Claude Code,
    its configuration folders, credentials or sessions. Run with -WhatIf to preview.
.EXAMPLE
    .\scripts\Install.ps1 -DesktopShortcut
.EXAMPLE
    .\scripts\Install.ps1 -ProfileName work -ConfigDirectory '%USERPROFILE%\.claude-work' -DesktopShortcut
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$InstallRoot,
    # Launcher profile to add to the configuration (existing ones are kept).
    [string]$ProfileName,
    # CLAUDE_CONFIG_DIR of that profile; "default" unsets the variable; omit to inherit.
    [string]$ConfigDirectory,
    # The profile removes variables that would override the Claude Code login.
    [switch]$IsolateAuthEnvironment,
    [ValidateSet('auto', 'en', 'pt-BR')][string]$Language,
    [switch]$SetDefaultProfile,
    [switch]$DesktopShortcut,
    [switch]$StartMenuShortcut,
    [string]$ShortcutName = 'Moorkeep',
    [string]$ShortcutIcon,
    # Allow replacing a shortcut that points elsewhere. The original is backed up.
    [switch]$ReplaceShortcut,
    [string]$DesktopPath = [Environment]::GetFolderPath('Desktop'),
    [string]$StartMenuPath = [Environment]::GetFolderPath('Programs'),
    [string]$ConfigPath,
    # Overwrite a changed installation of the same version.
    [switch]$Force,
    # Change the settings given here in an existing profile. Others are kept.
    [switch]$UpdateProfile
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Install.Common.ps1')

$isolationVariables = @(
    'ANTHROPIC_API_KEY', 'ANTHROPIC_AUTH_TOKEN', 'ANTHROPIC_PROFILE', 'ANTHROPIC_BASE_URL', 'CLAUDE_CODE_OAUTH_TOKEN',
    'CLAUDE_CODE_USE_BEDROCK', 'CLAUDE_CODE_USE_VERTEX', 'CLAUDE_CODE_USE_FOUNDRY', 'CLAUDE_SECURESTORAGE_CONFIG_DIR')

# --- 1. Locate and verify the package ------------------------------------------
$packageRoot = Split-Path -Parent $PSScriptRoot
$versionFile = Join-Path $packageRoot 'VERSION'
$sourceDirectory = Join-Path $packageRoot 'src'
if (-not (Test-Path -LiteralPath $versionFile) -or -not (Test-Path -LiteralPath $sourceDirectory)) {
    throw "Run Install.ps1 from an extracted release package or a source checkout (VERSION and src\ not found next to scripts\)."
}
$version = ([System.IO.File]::ReadAllText($versionFile)).Trim()
if ($version -notmatch $script:VersionPattern) { throw "Invalid VERSION '$version'." }
if (Test-Path -LiteralPath (Join-Path $packageRoot $script:ManifestName)) {
    if (-not (Test-FileManifest -Directory $packageRoot)) {
        throw 'The package does not match its file manifest (a file was changed, added or removed). Download it again.'
    }
}

if (-not $InstallRoot) { $InstallRoot = Get-DefaultInstallRoot }
$InstallRoot = Resolve-FullPath -Path $InstallRoot
$shim = Join-Path $InstallRoot 'moorkeep.cmd'

# --- 2. Validate every requested change before writing anything ----------------
# -PassThru: another Moorkeep may already be loaded in this PowerShell session.
$module = Import-Module (Join-Path $sourceDirectory 'Moorkeep\Moorkeep.psd1') -Force -PassThru
if (-not $ConfigPath) { $ConfigPath = (& $module { Get-MoorkeepPaths }).ConfigFile }
$ConfigPath = Resolve-FullPath -Path $ConfigPath
$existingConfiguration = & $module { param($p) Read-MoorkeepConfiguration -Path $p } $ConfigPath
$protected = @($existingConfiguration.Profiles.Values | ForEach-Object { $_.Directory } | Where-Object { $_ })
if ($ConfigDirectory -and $ConfigDirectory -cne 'default') {
    $protected += & $module { param($v) Resolve-ProfileDirectory -Value $v -Context '-ConfigDirectory' } $ConfigDirectory
}
Assert-SafeInstallRoot -InstallRoot $InstallRoot -ProtectedDirectory $protected

$configurationJson = $null
if (($ConfigDirectory -or $IsolateAuthEnvironment -or $SetDefaultProfile) -and -not $ProfileName) {
    throw '-ConfigDirectory, -IsolateAuthEnvironment and -SetDefaultProfile require -ProfileName.'
}
if ($ProfileName -or $Language) {
    $existed = Test-Path -LiteralPath $ConfigPath
    if ($existed) { $data = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($ConfigPath, [System.Text.Encoding]::UTF8)) }
    else { $data = New-Object psobject -Property @{ schemaVersion = 1 } }
    $changed = -not $existed

    if ($ProfileName) {
        $wanted = [ordered]@{}
        if ($ConfigDirectory) { $wanted['configDir'] = $ConfigDirectory }
        if ($IsolateAuthEnvironment) { $wanted['removeEnvironment'] = $isolationVariables }
        if (-not $data.PSObject.Properties['profiles']) {
            Add-Member -InputObject $data -NotePropertyName profiles -NotePropertyValue (New-Object psobject)
            # Keep the plain "default" profile available next to the new one.
            if ($ProfileName -ne 'default') {
                Add-Member -InputObject $data.profiles -NotePropertyName default -NotePropertyValue (New-Object psobject)
                if (-not $existed) { Add-Member -InputObject $data -NotePropertyName defaultProfile -NotePropertyValue $ProfileName }
                else { Add-Member -InputObject $data -NotePropertyName defaultProfile -NotePropertyValue 'default' -Force }
            }
        }
        $current = $data.profiles.PSObject.Properties[$ProfileName]
        if (-not $current) {
            Add-Member -InputObject $data.profiles -NotePropertyName $ProfileName -NotePropertyValue ([pscustomobject]$wanted)
            $changed = $true
        }
        else {
            # Merge: a setting that was not passed, such as removeEnvironment, is never dropped.
            foreach ($key in @($wanted.Keys)) {
                $existingValue = $current.Value.PSObject.Properties[$key]
                if ($existingValue -and (ConvertTo-Json -InputObject $existingValue.Value -Compress) -ceq (ConvertTo-Json -InputObject $wanted[$key] -Compress)) { continue }
                if (-not $UpdateProfile) { throw "Profile '$ProfileName' already exists with a different '$key'. Edit '$ConfigPath' or use -UpdateProfile." }
                Add-Member -InputObject $current.Value -NotePropertyName $key -NotePropertyValue $wanted[$key] -Force
                $changed = $true
            }
        }
        if ($SetDefaultProfile -and (-not $data.PSObject.Properties['defaultProfile'] -or $data.defaultProfile -cne $ProfileName)) {
            Add-Member -InputObject $data -NotePropertyName defaultProfile -NotePropertyValue $ProfileName -Force
            $changed = $true
        }
    }
    if ($Language -and (-not $data.PSObject.Properties['language'] -or $data.language -cne $Language)) {
        Add-Member -InputObject $data -NotePropertyName language -NotePropertyValue $Language -Force
        $changed = $true
    }
    if ($changed) {
        $configurationJson = $data | ConvertTo-Json -Depth 6
        # Validate the result with the same parser the launcher uses.
        $probe = Join-Path ([System.IO.Path]::GetTempPath()) "moorkeep-config-$([Guid]::NewGuid().ToString('N')).json"
        try {
            [System.IO.File]::WriteAllText($probe, $configurationJson, (New-Object System.Text.UTF8Encoding($false)))
            [void](& $module { param($p) Read-MoorkeepConfiguration -Path $p } $probe)
        }
        finally { if (Test-Path -LiteralPath $probe) { Remove-Item -LiteralPath $probe -Force } }
    }
}

$shortcutRequests = @()
if ($DesktopShortcut) { $shortcutRequests += Join-Path $DesktopPath "$ShortcutName.lnk" }
if ($StartMenuShortcut) { $shortcutRequests += Join-Path $StartMenuPath "$ShortcutName.lnk" }
if ($shortcutRequests.Count -gt 0 -and $ShortcutName -notmatch '^[^\\/:*?"<>|]{1,80}$') { throw "Invalid shortcut name '$ShortcutName'." }
foreach ($path in $shortcutRequests) {
    $target = Get-ShortcutTarget -Path $path
    if ($null -ne $target -and -not [string]::Equals($target, $shim, [StringComparison]::OrdinalIgnoreCase) -and -not $ReplaceShortcut) {
        throw "A shortcut already exists at '$path' and points to '$target'. Use -ReplaceShortcut (it will be backed up) or -ShortcutName."
    }
}

$versions = Join-Path $InstallRoot 'versions'
$destination = Join-Path $versions $version
$oldVersion = Get-PointerVersion -InstallRoot $InstallRoot

if (-not $PSCmdlet.ShouldProcess($InstallRoot, "Install Moorkeep $version")) {
    Write-Host "Would create or update: $destination"
    Write-Host "Would write:            $shim, moorkeep.ps1, current.txt, previous.txt"
    if ($configurationJson) { Write-Host "Would update:           $ConfigPath (backup kept if it exists)" }
    foreach ($path in $shortcutRequests) { Write-Host "Would create shortcut:  $path" }
    return
}

# --- 3. Stage and self-test the new version ------------------------------------
[void][System.IO.Directory]::CreateDirectory($versions)
$marker = Join-Path $InstallRoot $script:MarkerName
if (-not (Test-Path -LiteralPath $marker)) { Set-TextFile -Path $marker -Content 'Moorkeep installation folder.' }

$staging = Join-Path $versions "staging-$([Guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    [void][System.IO.Directory]::CreateDirectory((Join-Path $staging 'scripts\lib'))
    Copy-Item -LiteralPath (Join-Path $sourceDirectory 'moorkeep.ps1') -Destination $staging
    Copy-Item -LiteralPath (Join-Path $sourceDirectory 'Moorkeep') -Destination $staging -Recurse
    foreach ($name in 'Install.ps1', 'Uninstall.ps1', 'Rollback.ps1', 'Update.ps1') {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $staging 'scripts')
    }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'lib\Install.Common.ps1') -Destination (Join-Path $staging 'scripts\lib')
    Copy-Item -LiteralPath $versionFile -Destination $staging
    $license = Join-Path $packageRoot 'LICENSE'
    if (Test-Path -LiteralPath $license) { Copy-Item -LiteralPath $license -Destination $staging }
    Set-TextFile -Path (Join-Path $staging $script:ManifestName) -Content ((@(Get-FileManifest -Directory $staging) -join "`n") + "`n")

    if (-not (Test-VersionDirectory -Directory $staging -Version $version)) {
        throw "The new version failed its self-test; the current installation was not changed."
    }

    # --- 4. Activate, all or nothing --------------------------------------------
    $entryPoints = @(
        @{ Path = $shim; Source = (Join-Path $sourceDirectory 'shim\moorkeep.cmd'); Encoding = (New-Object System.Text.ASCIIEncoding) }
        @{ Path = (Join-Path $InstallRoot 'moorkeep.ps1'); Source = (Join-Path $sourceDirectory 'shim\moorkeep.ps1'); Encoding = (New-Object System.Text.UTF8Encoding($true)) }
    )
    # Remember everything activation may change, to put it back on any failure.
    $snapshot = @{}
    foreach ($path in @($entryPoints | ForEach-Object { $_.Path }) + @((Join-Path $InstallRoot 'current.txt'), (Join-Path $InstallRoot 'previous.txt'))) {
        $snapshot[$path] = $null
        if (Test-Path -LiteralPath $path -PathType Leaf) { $snapshot[$path] = [System.IO.File]::ReadAllBytes($path) }
    }

    $replaced = $null
    $created = $false
    try {
        if (Test-Path -LiteralPath $destination) {
            $installedManifest = [System.IO.File]::ReadAllText((Join-Path $destination $script:ManifestName))
            $stagedManifest = [System.IO.File]::ReadAllText((Join-Path $staging $script:ManifestName))
            if ($installedManifest -ceq $stagedManifest -and (Test-FileManifest -Directory $destination)) {
                Write-Host "Version $version is already installed and intact."
            }
            else {
                if (-not $Force) { throw "Version $version is already installed with different content. Use -Force to replace it." }
                $replaced = Join-Path $versions "replaced-$([Guid]::NewGuid().ToString('N').Substring(0, 8))"
                [System.IO.Directory]::Move($destination, $replaced)
                [System.IO.Directory]::Move($staging, $destination)
                $created = $true
            }
        }
        else {
            [System.IO.Directory]::Move($staging, $destination)
            $created = $true
        }

        foreach ($entryPoint in $entryPoints) {
            $content = [System.IO.File]::ReadAllText($entryPoint.Source)
            if (-not (Test-Path -LiteralPath $entryPoint.Path) -or [System.IO.File]::ReadAllText($entryPoint.Path) -cne $content) {
                Set-TextFile -Path $entryPoint.Path -Content $content -Encoding $entryPoint.Encoding
            }
        }
        if ($oldVersion -and $oldVersion -ne $version) { Set-PointerVersion -InstallRoot $InstallRoot -Name previous -Version $oldVersion }
        Set-PointerVersion -InstallRoot $InstallRoot -Name current -Version $version

        $savedNoPause = $env:MOORKEEP_NO_PAUSE
        try {
            $env:MOORKEEP_NO_PAUSE = '1'
            $probe = Invoke-VersionProbe -FilePath $shim -ArgumentList 'version'
        }
        finally { $env:MOORKEEP_NO_PAUSE = $savedNoPause }
        if ($probe.ExitCode -ne 0 -or $probe.Output -ne $version) {
            throw "The installed launcher did not start version $version (exit code $($probe.ExitCode)): $($probe.Output)"
        }
    }
    catch {
        $failure = $_
        if ($created -and (Test-Path -LiteralPath $destination)) { Remove-OwnedDirectory -InstallRoot $InstallRoot -Path $destination }
        if ($replaced -and (Test-Path -LiteralPath $replaced)) { [System.IO.Directory]::Move($replaced, $destination) }
        foreach ($path in @($snapshot.Keys)) {
            if ($null -eq $snapshot[$path]) {
                if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
            }
            else { [System.IO.File]::WriteAllBytes($path, $snapshot[$path]) }
        }
        throw "Installation failed and was undone. $($failure.Exception.Message)"
    }
    if ($replaced) { Remove-OwnedDirectory -InstallRoot $InstallRoot -Path $replaced }
}
finally {
    if (Test-Path -LiteralPath $staging) { Remove-OwnedDirectory -InstallRoot $InstallRoot -Path $staging }
}

# Keep only the active and the previous version.
$keep = @($version, (Get-PointerVersion -InstallRoot $InstallRoot -Name previous))
foreach ($directory in Get-ChildItem -LiteralPath $versions -Directory -Force) {
    if ($directory.Name -match $script:VersionPattern -and $keep -notcontains $directory.Name) {
        try { Remove-OwnedDirectory -InstallRoot $InstallRoot -Path $directory.FullName }
        catch { Write-Warning "Could not remove old version $($directory.Name): $($_.Exception.Message)" }
    }
}

# --- 5. Configuration and shortcuts --------------------------------------------
if ($configurationJson) {
    [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $ConfigPath))
    if (Test-Path -LiteralPath $ConfigPath) {
        $backup = "$ConfigPath.bak-$(Get-Date -Format 'yyyyMMdd-HHmmssfff')"
        Copy-Item -LiteralPath $ConfigPath -Destination $backup
        Write-Host "Configuration backup:  $backup"
    }
    Set-TextFile -Path $ConfigPath -Content $configurationJson
    Write-Host "Configuration written: $ConfigPath"
}

if ($shortcutRequests.Count -gt 0) {
    $record = Get-InstallRecord -InstallRoot $InstallRoot
    if ($record.damaged) { throw 'install.json is damaged, so shortcuts cannot be changed safely. The program was installed; fix or delete that file and run again.' }
    foreach ($path in $shortcutRequests) {
        $entry = @($record.shortcuts | Where-Object { $_.path -eq $path })
        if ($entry.Count -eq 0) {
            $original = ''
            $target = Get-ShortcutTarget -Path $path
            if ($null -ne $target -and -not [string]::Equals($target, $shim, [StringComparison]::OrdinalIgnoreCase)) {
                $backups = Join-Path $InstallRoot 'backups'
                [void][System.IO.Directory]::CreateDirectory($backups)
                $original = Join-Path $backups ("{0}-{1}.lnk" -f [System.IO.Path]::GetFileNameWithoutExtension($path), (Get-Date -Format 'yyyyMMdd-HHmmssfff'))
                Copy-Item -LiteralPath $path -Destination $original
                Write-Host "Shortcut backup:       $original"
            }
            $record.shortcuts = @($record.shortcuts) + [pscustomobject]@{ path = $path; backup = $original }
            # Record before changing the shortcut, so an interruption stays reversible.
            Save-InstallRecord -InstallRoot $InstallRoot -Record $record
        }
        $arguments = ''
        if ($ProfileName) { $arguments = "--profile $ProfileName" }
        Set-LauncherShortcut -Path $path -Target $shim -Arguments $arguments -Icon $ShortcutIcon
        Write-Host "Shortcut:              $path"
    }
}

Write-Host "Moorkeep $version is installed in $InstallRoot"
Write-Host "Start it with:         $shim"
Write-Host "Check the setup with:  `"$shim`" doctor"
