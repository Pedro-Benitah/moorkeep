Set-StrictMode -Version 2.0

$script:ModuleRoot = $PSScriptRoot

foreach ($relative in @(
        'Core\Process.ps1'
        'Core\Config.ps1'
        'Core\Claude.ps1'
        'Core\Workspace.ps1'
        'Core\Terminal.ps1'
        'UI\Strings.ps1'
        'UI\Menu.ps1'
        'App.ps1'
    )) {
    . (Join-Path $PSScriptRoot $relative)
}

Export-ModuleMember -Function 'Invoke-Moorkeep', 'Resolve-MoorkeepArgument'
