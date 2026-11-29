# Contributing

Bug reports and small, focused pull requests are welcome.

## Before you start

- For anything larger than a fix, open an issue first.
- Out of scope: modifying Claude Code, reading its internal files, handling credentials, automatic
  profile rotation, remote auto-update, and operating systems that cannot be tested here.

## Development

Requirements: Windows 10 1809+ or Windows 11, Windows PowerShell 5.1 (PowerShell 7 optional),
Python 3.9+ for the console tests, Git.

```powershell
.\scripts\dev\Get-DevTools.ps1 -IncludeGitleaks   # into .tools\, hash-verified
.\scripts\dev\Invoke-Checks.ps1                   # syntax, analyzer, Pester
python -m unittest discover -s tests/E2E -v       # pseudo console tests
.\scripts\dev\Test-Publishable.ps1                # allowed files, personal paths, secrets
.\scripts\dev\Repair-Encoding.ps1                 # after editing .ps1 or .cmd files
```

## Rules

- PowerShell must run on 5.1. `.ps1`, `.psm1` and `.psd1` files are UTF-8 **with BOM** and CRLF;
  `.cmd` files are ASCII with CRLF.
- Never pass user data through `Invoke-Expression` or a command string. Use argument lists.
- Tests must not need a Claude account, must not run the real `claude`, and must stay inside
  temporary folders. Extend the test double in `tests/Fixtures/FakeClaude.cs` instead.
- A bug fix comes with a test that fails without it.
- User-facing strings go in both files under `src/Moorkeep/Locales/`.
- Use only synthetic data in tests, screenshots and issues.
- Update `CHANGELOG.md`.

## Releasing

1. Set the version in `VERSION` and `src/Moorkeep/Moorkeep.psd1`, and date the changelog entry.
2. Merge to `main` with CI green.
3. Tag `vX.Y.Z` and push the tag. The release workflow rebuilds, tests, attests and publishes the
   package with `SHA256SUMS.txt`.
