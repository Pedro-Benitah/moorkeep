<#
.SYNOPSIS
    Fails if anything that should not be public is tracked by Git.
.DESCRIPTION
    1. Every tracked file must match the explicit allow list.
    2. No tracked text may contain a personal user path, an e-mail address or a
       credential-shaped string.
    3. Commit authors and committers must use GitHub no-reply addresses.
    This complements, and does not replace, the gitleaks scan and a manual review.
    -DenyListPath adds private words (one per line) kept outside the repository.
#>
[CmdletBinding()]
param([string]$DenyListPath)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$problems = New-Object System.Collections.ArrayList

$allowed = @(
    '^(README\.md|README\.pt-BR\.md|LICENSE|CHANGELOG\.md|CONTRIBUTING\.md|SECURITY\.md|VERSION)$'
    '^(\.gitignore|\.gitattributes|\.editorconfig|PSScriptAnalyzerSettings\.psd1)$'
    '^src/(moorkeep\.ps1|shim/moorkeep\.(cmd|ps1))$'
    '^src/Moorkeep/(Moorkeep\.ps[dm]1|App\.ps1|Core/[A-Za-z]+\.ps1|UI/[A-Za-z]+\.ps1|Locales/[A-Za-z-]+\.psd1)$'
    '^scripts/([A-Za-z]+\.ps1|lib/[A-Za-z.]+\.ps1|dev/[A-Za-z-]+\.ps1)$'
    '^tests/(TestHelpers\.psm1|PSScriptAnalyzerSettings\.psd1)$'
    '^tests/(Unit|Integration|Install)/[A-Za-z]+\.Tests\.ps1$'
    '^tests/Fixtures/FakeClaude\.cs$'
    '^tests/E2E/[a-z_0-9]+\.py$'
    '^docs/[A-Za-z.-]+\.(md|json)$'
    '^assets/demo\.svg$'
    '^\.github/(dependabot\.yml|workflows/[a-z-]+\.yml|ISSUE_TEMPLATE/[a-z_-]+\.yml|pull_request_template\.md)$'
)

$forbidden = [ordered]@{
    'personal Windows path'  = '(?i)[A-Z]:[\\/]+Users[\\/]+(?!Public\b|<|you\b)[A-Za-z0-9._-]+'
    'personal Unix path'     = '(?i)/(c/Users|home)/(?!<|you\b|runner\b)[A-Za-z0-9._-]+'
    'e-mail address'         = '(?i)\b[A-Z0-9._%+-]+@(?!users\.noreply\.github\.com\b|example\.(com|org)\b|anthropic\.com\b)[A-Z0-9-]+(\.[A-Z0-9-]+)*\.(com|net|org|io|dev|br)\b'
    'Anthropic key'          = 'sk-ant-[A-Za-z0-9_-]{8,}'
    'GitHub token'           = '\b(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})'
    'AWS access key'         = '\bAKIA[0-9A-Z]{16}\b'
    'private key block'      = '-----BEGIN [A-Z ]*PRIVATE KEY-----'
}

if ($DenyListPath) {
    $index = 0
    foreach ($word in [System.IO.File]::ReadAllLines($DenyListPath)) {
        if ($word.Trim()) {
            $index++
            # The word itself is never printed.
            $forbidden["private deny-list entry #$index"] = '(?i)' + [regex]::Escape($word.Trim())
        }
    }
}

Push-Location -LiteralPath $root
try {
    $tracked = @(git -c core.quotepath=false ls-files)
    if ($LASTEXITCODE -ne 0 -or $tracked.Count -eq 0) { throw 'git ls-files returned nothing.' }
    foreach ($file in $tracked) {
        if (@($allowed | Where-Object { $file -cmatch $_ }).Count -eq 0) {
            [void]$problems.Add("not on the allow list: $file")
            continue
        }
        $text = [System.IO.File]::ReadAllText((Join-Path $root $file))
        foreach ($rule in $forbidden.Keys) {
            foreach ($match in [regex]::Matches($text, $forbidden[$rule])) {
                $line = ($text.Substring(0, $match.Index) -split "`n").Count
                [void]$problems.Add("$rule in ${file}:$line")  # location only, never the value
            }
        }
    }

    $identities = @(git log --all --format='%ae%n%ce')
    foreach ($identity in ($identities | Sort-Object -Unique)) {
        if ($identity -and $identity -notmatch '@users\.noreply\.github\.com$|^noreply@github\.com$') {
            [void]$problems.Add('a commit uses an address that is not a GitHub no-reply address')
        }
    }
    $messages = @(git log --all --format='%B') -join "`n"
    foreach ($rule in $forbidden.Keys) {
        if ([regex]::IsMatch($messages, $forbidden[$rule])) { [void]$problems.Add("$rule in a commit message") }
    }
}
finally { Pop-Location }

if ($problems.Count -gt 0) {
    $problems | ForEach-Object { Write-Host $_ }
    Write-Host "Publishable check FAILED ($($problems.Count) problems)."
    exit 1
}
Write-Host "Publishable check passed: $($tracked.Count) tracked files."
exit 0
