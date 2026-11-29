# Design decisions

Sources were consulted on 2026-11-28.

| # | Decision | Reason | Source |
| --- | --- | --- | --- |
| 1 | Name "Moorkeep"; no Anthropic names in the product name or logo | Anthropic allows saying in plain text that a product runs Claude Code, not using its names as part of a product name. The provisional name "SessionDeck" was dropped because several projects use it, including session tools for the same CLI. No trademark register search was performed. | [Legal and compliance](https://code.claude.com/docs/en/legal-and-compliance) |
| 2 | Never handle credentials, never intermediate requests, never rotate accounts | Same page: third parties may not collect or route subscription credentials. Users sign in to the unmodified CLI. | [Legal and compliance](https://code.claude.com/docs/en/legal-and-compliance) |
| 3 | Use only documented commands; `claude agents --json` for listing | The documentation tells scripts not to parse job state files. Agent view is a research preview and changes. | [Agent view](https://code.claude.com/docs/en/agent-view), [CLI reference](https://code.claude.com/docs/en/cli-reference) |
| 4 | Pass no model, effort, language or permission flags | They persist in Claude Code settings; passing them would override the user. | [Settings](https://code.claude.com/docs/en/settings) |
| 5 | PowerShell module + thin `.cmd` shim, no compiled binary | Auditable, no runtime to install, testable with Pester. | |
| 6 | Target Windows PowerShell 5.1; test PowerShell 7 in CI | 5.1 ships with Windows. | [PowerShell docs](https://learn.microsoft.com/en-us/powershell/) |
| 7 | `-ExecutionPolicy RemoteSigned` for the launcher process only, then hand the caller's value back | The Windows client default is Restricted. The process setting is not persisted, but children inherit it through an environment variable. Policy is not a security boundary, and Group Policy still wins. | [about_Execution_Policies](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies?view=powershell-5.1) |
| 8 | `wt -w 0 new-tab -d <folder>`, with `;` escaped and profile/folder passed as arguments | `;` separates wt commands, and a new tab may not inherit the caller's environment. | [Windows Terminal command line](https://learn.microsoft.com/en-us/windows/terminal/command-line-arguments) |
| 9 | Own PATH search that ignores relative entries | `where.exe` also searches the current directory, so a project folder could supply its own `claude.cmd`. | |
| 10 | Invalid configuration fails closed | Falling back could mix profiles. | |
| 11 | Versioned install, no auto-update, checksum-verified offline updater | No remote code runs unless the user downloaded and chose it. | [Semantic Versioning](https://semver.org/) |
| 12 | First release is 0.1.0 | Real-world use is limited; agent view itself is a preview. | [Semantic Versioning](https://semver.org/) |
| 13 | Pester 6.2.0, PSScriptAnalyzer 1.25.0 and gitleaks 8.30.1, pinned by hash | Reproducible CI without global installs or extra actions. | [Pester](https://pester.dev/), [PSScriptAnalyzer](https://learn.microsoft.com/en-us/powershell/utility-modules/psscriptanalyzer/overview), [gitleaks](https://github.com/gitleaks/gitleaks) |
| 14 | Actions pinned to commit SHAs, read-only token by default, no `pull_request_target` | GitHub's secure-use guidance. | [Secure use](https://docs.github.com/en/actions/reference/security/secure-use) |
| 15 | No CodeQL badge or claim for the PowerShell code | CodeQL does not support PowerShell. | [Supported languages](https://codeql.github.com/docs/codeql-overview/supported-languages-and-frameworks/) |
| 16 | `exec` only through a PowerShell entry point; the `.cmd` refuses it | `cmd.exe` parses the command line before a batch file runs, so no batch code can make `%*` safe. A compiled launcher would avoid this at the cost of shipping a binary. | |
| 17 | Session queries run in the folder of `claude`; batch targets get `NoDefaultCurrentDirectoryInExePath=1` | Opening the menu must not run anything a project folder provides. | |
| 18 | MIT license | All code in the repository is original; test tools are downloaded, not redistributed. | |

## Related projects

Other launchers and session tools for the same CLI exist, for example
[claude-launcher](https://github.com/NikolajGranzow/claude-launcher),
[claunchpad](https://github.com/efesengul/claunchpad) and
[claude-menu](https://github.com/Sl0oth/claude-menu). This project does not claim to be the first.
What it focuses on, and what you can check in this repository: returning from `/bg` through the
native agent view, per-process profile isolation, a reversible versioned installer, and tests that
run without a Claude account.

## Out of scope for 0.1.0 (backlog)

1. Verify and document PowerShell 7 as the shim's host.
2. Signed releases (code signing certificate) for AllSigned environments.
3. Publishing to winget or Scoop.
4. A `moorkeep uninstall` / `update` command that wraps the scripts.
5. Using a documented "moved to background" signal if Claude Code ever provides one.
6. A custom icon.
