# Testing

## Layers

| Layer | Location | claude | Console | What it covers |
| --- | --- | --- | --- | --- |
| Unit | `tests/Unit` | simulated or none | none | quoting, environment scoping, program resolution, configuration, session parsing, background detection, workspaces, new-tab command, translations, repository rules |
| Integration | `tests/Integration` | simulated | redirected input | the real entry script: menu actions, `/bg` regression, profiles, pass-through, errors |
| Installation | `tests/Install` | simulated | redirected input | release package, install, upgrade, rollback, update, uninstall, shortcuts, hostile cases |
| Console end-to-end | `tests/E2E` | simulated | real pseudo console, real key presses | menu keys, window kept after `/bg`, Ctrl+C, typed paths, installed shim, terminal redraw |

The simulated `claude` ([FakeClaude.cs](../tests/Fixtures/FakeClaude.cs)) is compiled when the tests
run. It records arguments, folder and selected environment variables, and plays scripted scenarios.
A second, window-less copy stands in for `wt.exe`. Tests need no account, consume no AI quota and
work only in temporary folders.

No line-coverage percentage is claimed. Tests are organised around the flows that can lose a window,
mix profiles, run unintended code or damage files.

## Running

```powershell
.\scripts\dev\Get-DevTools.ps1
.\scripts\dev\Invoke-Checks.ps1
python -m unittest discover -s tests/E2E -v
```

Current CI results are on the [Actions page](https://github.com/Pedro-Benitah/moorkeep/actions/workflows/ci.yml).

## Results before the first release

| Check | Local machine | GitHub `windows-2025` runner |
| --- | --- | --- |
| Pester 6.2.0, Windows PowerShell 5.1 | 183 passed, 0 failed | 183 passed, 0 failed (5.1.26100.33822) |
| Pester 6.2.0, PowerShell 7 | not available | 183 passed, 0 failed (7.6.10) |
| Console end-to-end | 8 passed | 8 passed |
| PSScriptAnalyzer 1.25.0 | 0 findings | 0 findings on both shells |
| gitleaks 8.30.1, full history | no leaks | no leaks |
| Package: build, install from the zip, run, uninstall | covered by tests | passed |

Exceptions to analyzer rules are listed in the two settings files or next to the code. As a mutation
spot check, three security fixes were removed from a copy of the code and the five matching
regression tests failed.

The first runs on the hosted runner failed and exposed problems the local machine had hidden: static
analysis auto-loaded the runner's older Pester, `TEMP` was an 8.3 short path, and on a UTF-8 console
a byte order mark ahead of redirected input swallowed the first menu key.

### 0.1.1

Checking the published 0.1.0 package by following the README literally showed that the documented
`-WhatIf` preview failed, although a test existed: it ran the installer inside the test process.
`tests/Install/Preview.Tests.ps1` now runs previews with `powershell -File`; three of its four cases
failed before the fix. With the fix: 187 passed locally on Windows PowerShell 5.1. Results on both
shells are on the Actions page.

The published 0.1.0 package was also verified from outside: SHA-256 matched `SHA256SUMS.txt`,
`gh attestation verify` tied it to the release workflow and tagged commit, its 30 program files were
identical to an anonymous clone of the tag, and install, `doctor` and uninstall worked in a temporary
folder.

### Observed with the real Claude Code

Local machine, 2026-11-28. Claude Code 2.1.332, installed launcher built from the release package,
disposable sessions in a temporary folder, in a pseudo console. The only change to the launcher after
this run is the byte order mark handling for redirected input.

| Scenario | Result |
| --- | --- |
| `doctor` finds claude and lists sessions | observed |
| `/bg`: window returns to Moorkeep and the native agent view opens by itself | observed |
| Esc in that agent view returns to the menu | observed |
| `A` lists the disposable session, attaches and returns to the menu | observed |
| Left arrow, staying in the agent view longer than 15 s: only a notice, no second agent view | observed |
| Pre-existing sessions untouched; disposable sessions removed afterwards | observed |

## Compatibility

| Environment | Status |
| --- | --- |
| Windows 11 Pro (build 26300), Windows PowerShell 5.1.26100 | Tested locally, including the real Claude Code run above |
| GitHub `windows-2025` runner, Windows PowerShell 5.1.26100 and PowerShell 7.6.10 | Automated suite with the simulated claude, in CI |
| PowerShell 7 as host for real daily use | Not verified. The installed shim always uses 5.1 |
| Windows 10, Windows Terminal older than 1.25, Group Policy restrictions | Not tested |
| npm-installed `claude.cmd` | Only with a simulated batch file |
| macOS, Linux, WSL | Not supported |

## Not verified yet

- Opening a real Windows Terminal tab or fallback window with `T`. Tests check the command line
  against a stand-in `wt.exe` and run the resulting launcher arguments, but no visible window was
  opened. Manual check: press `T`, confirm a tab appears with the same profile and folder.
- Double-clicking the shortcut on a visible desktop (the shim it points to is tested in a pseudo
  console). Manual check: open it, type `x`.
- The `S` shell in daily use.
- Behaviour with future Claude Code versions; agent view is a research preview.
