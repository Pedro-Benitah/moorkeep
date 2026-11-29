@{
    RootModule        = 'Moorkeep.psm1'
    ModuleVersion     = '0.1.1'
    GUID              = '6f4f2a43-6d0f-4c8e-9a53-0b1f7d2c5e91'
    Author            = 'Pedro Benitah'
    Copyright         = '(c) 2026 Pedro Benitah. MIT License.'
    Description       = 'A persistent Windows console for Claude Code sessions. Unofficial; not affiliated with Anthropic.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @('Invoke-Moorkeep', 'Resolve-MoorkeepArgument')
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
