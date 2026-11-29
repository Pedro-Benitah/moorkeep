# Moorkeep entry point. No param() block on purpose: arguments after "exec" must
# reach claude exactly as typed.

$ErrorActionPreference = 'Stop'
$callDepth = @(Get-PSCallStack).Count
$arguments = @($args | ForEach-Object { [string]$_ })

# "--spawned" means Moorkeep opened this tab or window itself (without the shim).
$spawned = $false

function Wait-BeforeClosing([int]$Code) {
    if ($spawned -and $Code -ne 0 -and -not [Console]::IsInputRedirected) {
        [void](Read-Host 'Press Enter to close this window')
    }
}

try {
    Import-Module (Join-Path $PSScriptRoot 'Moorkeep\Moorkeep.psd1') -Force
    $arguments = @(Resolve-MoorkeepArgument -ScriptPath $PSCommandPath -Fallback $arguments -CallDepth $callDepth)
    $spawned = $arguments.Count -gt 0 -and $arguments[-1] -ceq '--spawned'
    $result = @(Invoke-Moorkeep -ArgumentList $arguments -EntryScript $PSCommandPath)
    $code = [int]$result[-1]
    Wait-BeforeClosing $code
    exit $code
}
catch {
    Write-Host "[ERROR] Moorkeep stopped unexpectedly: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor DarkGray
    Write-Host 'No Claude Code session was affected. You can still run "claude agents" from any terminal.' -ForegroundColor Yellow
    Wait-BeforeClosing 70
    exit 70
}
