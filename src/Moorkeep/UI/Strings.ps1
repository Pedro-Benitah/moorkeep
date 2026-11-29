function Get-UiStrings {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Returns a string table.')]
    param(
        [string]$Language = 'auto',
        [string]$SystemCulture = (Get-UICulture).Name
    )

    if ($Language -eq 'auto') {
        if ($SystemCulture -like 'pt*') { $Language = 'pt-BR' } else { $Language = 'en' }
    }
    if (@('en', 'pt-BR') -notcontains $Language) { $Language = 'en' }
    return Import-PowerShellDataFile -LiteralPath (Join-Path $script:ModuleRoot "Locales\$Language.psd1")
}
