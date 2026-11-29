# Repository hygiene and consistency checks.

BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'TestHelpers.psm1') -Force
    $root = Get-RepositoryRoot
    $version = ([System.IO.File]::ReadAllText((Join-Path $root 'VERSION'))).Trim()
    $locales = @{}
    foreach ($name in 'en', 'pt-BR') {
        $locales[$name] = Import-PowerShellDataFile -LiteralPath (Join-Path $root "src\Moorkeep\Locales\$name.psd1")
    }
    function Get-Placeholder($value) {
        @([regex]::Matches((@($value) -join "`n"), '\{\d[^}]*\}') | ForEach-Object { $_.Value } | Sort-Object) -join ','
    }
}

Describe 'Versioning' {
    It 'is a semantic version' { $version | Should -Match '^\d+\.\d+\.\d+$' }
    It 'matches the module manifest' {
        (Import-PowerShellDataFile -LiteralPath (Join-Path $root 'src\Moorkeep\Moorkeep.psd1')).ModuleVersion | Should -Be $version
    }
    It 'has a changelog entry' {
        [System.IO.File]::ReadAllText((Join-Path $root 'CHANGELOG.md')) | Should -Match ([regex]::Escape("## [$version]"))
    }
}

Describe 'Translations' {
    It 'have the same keys' {
        (@($locales['pt-BR'].Keys) | Sort-Object) -join ',' | Should -Be ((@($locales['en'].Keys) | Sort-Object) -join ',')
    }
    It 'use the same placeholders' {
        foreach ($key in $locales['en'].Keys) {
            Get-Placeholder $locales['pt-BR'][$key] | Should -Be (Get-Placeholder $locales['en'][$key]) -Because $key
        }
    }
    It 'define every string the code uses' {
        $source = @(Get-ChildItem -LiteralPath (Join-Path $root 'src\Moorkeep') -Recurse -Filter '*.ps1' | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n"
        foreach ($match in [regex]::Matches($source, '(?i)\$app\.Text\.(\w+)')) {
            $locales['en'].ContainsKey($match.Groups[1].Value) | Should -BeTrue -Because $match.Groups[1].Value
        }
    }
}

Describe 'Source safety' {
    BeforeAll {
        $production = @(Get-ChildItem -LiteralPath (Join-Path $root 'src'), (Join-Path $root 'scripts') -Recurse -File |
                Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1' })
    }
    It 'never evaluates strings as code or weakens the execution policy' {
        foreach ($file in $production) {
            $text = [System.IO.File]::ReadAllText($file.FullName)
            $text | Should -Not -Match '(?i)Invoke-Expression|\biex\b|Set-ExecutionPolicy' -Because $file.Name
            $text | Should -Not -Match '(?i)-ExecutionPolicy[''",\s]+(Bypass|Unrestricted)' -Because $file.Name
        }
    }
    It 'does not read Claude Code credentials or state files' {
        foreach ($file in $production) {
            [System.IO.File]::ReadAllText($file.FullName) | Should -Not -Match '\.credentials\.json|\.claude\.json|history\.jsonl|state\.json''?\)?.*jobs' -Because $file.Name
        }
    }
    It 'saves PowerShell files as UTF-8 with BOM' {
        foreach ($file in $production) {
            $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
            ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeTrue -Because $file.Name
        }
    }
    It 'keeps the command shim ASCII with CRLF line endings' {
        $text = [System.IO.File]::ReadAllText((Join-Path $root 'src\shim\moorkeep.cmd'))
        $text | Should -Not -Match '[^\x00-\x7F]'
        ($text -replace "`r`n", '') | Should -Not -Match "`n"
    }
}
