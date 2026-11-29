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

## Results before the first release (local machine, 2026-11-28)

| Check | Result |
| --- | --- |
| Pester 6.2.0, Windows PowerShell 5.1 | 182 passed, 0 failed |
| Console end-to-end | 8 passed, 0 failed |
| PSScriptAnalyzer 1.25.0 | 0 findings (exceptions are listed in the two settings files or next to the code) |
| Mutation spot check | with three security fixes removed from a copy, the five matching regression tests failed |

### Observed with the real Claude Code

Claude Code 2.1.332, installed launcher built from the release package, disposable sessions in a
temporary folder, in a pseudo console:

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
| GitHub `windows-2025` runner, Windows PowerShell 5.1 and PowerShell 7 | Automated suite with the simulated claude, in CI |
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
