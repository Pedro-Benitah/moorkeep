# Moorkeep

A persistent Windows console for [Claude Code](https://code.claude.com/docs/en/overview) sessions:
send a session to the background and the window stays, with the agent view one step away.

[![CI](https://github.com/Pedro-Benitah/moorkeep/actions/workflows/ci.yml/badge.svg)](https://github.com/Pedro-Benitah/moorkeep/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Pedro-Benitah/moorkeep)](https://github.com/Pedro-Benitah/moorkeep/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

**English** · [Português (Brasil)](README.pt-BR.md)

> Moorkeep is an independent, unofficial project. It is not made, endorsed or supported by
> Anthropic. "Claude" and "Claude Code" are Anthropic's trademarks; they appear here only to say
> what Moorkeep works with. You need your own Claude Code installation and your own account.

![Demo: after /bg the window returns to the menu and opens the agent view](assets/demo.svg)

<sub>Rendered from a real run of the launcher in a pseudo console, with a simulated `claude` and synthetic data
([renderer](tests/E2E/render_demo.py)).</sub>

## The problem

If you start Claude Code from a desktop shortcut and type `/bg`, the CLI moves the session to the
background and then **exits on purpose** to free the terminal. A shortcut has no shell to go back
to, so the window can close. The session keeps running, but you have to open a terminal, set up the
same environment and run `claude agents` to get back to it.

Moorkeep keeps the window: when `claude` exits it returns to a menu, notices that your session
moved to the background and opens the [agent view](https://code.claude.com/docs/en/agent-view) for
you. The [technical explanation](docs/background-sessions.md) covers how it tells `/bg` apart from
the left-arrow shortcut.

## Features

- **A menu that stays open** after `claude` exits, normally or with an error.
- **Native session commands**, one key each: agent view, new, continue, resume, attach.
- **Working folders**: pick, paste or drag a folder; recent folders per profile.
- **Parallel sessions** in new Windows Terminal tabs, or new console windows without it.
- **Profiles** mapped to `CLAUDE_CONFIG_DIR`, chosen explicitly, never switched automatically.
- **Direct mode** from PowerShell: `moorkeep.ps1 exec <anything>` hands the arguments to `claude` unchanged.
- **Reversible install**: versioned folders, previous version kept, shortcut backups, safe uninstall.
- English and Brazilian Portuguese interface.

Moorkeep only calls documented `claude` commands. It does not modify Claude Code, read its
credentials or history, send data anywhere, or pass model, effort, language or permission flags:
your Claude Code settings keep deciding those.

## Requirements

| Requirement | Notes |
| --- | --- |
| Windows 10 1809 or later, or Windows 11 | See the [compatibility matrix](docs/testing.md#compatibility) for what was actually tested. |
| Windows PowerShell 5.1 | Included in Windows. The installed shim uses it. |
| Claude Code | Install it from the [official instructions](https://code.claude.com/docs/en/setup). |
| Windows Terminal | Optional; enables tabs. |

No administrator rights and no third-party PowerShell modules are needed to run it.

## Install

1. From the [latest release](https://github.com/Pedro-Benitah/moorkeep/releases/latest), download
   `moorkeep-<version>.zip` and `SHA256SUMS.txt` into the same folder.
2. In PowerShell, in that folder, verify the download. The two hashes must match:

   ```powershell
   (Get-FileHash .\moorkeep-0.1.1.zip -Algorithm SHA256).Hash.ToLower()
   Get-Content .\SHA256SUMS.txt
   ```

   With the GitHub CLI you can also verify where the package was built:
   `gh attestation verify .\moorkeep-0.1.1.zip --repo Pedro-Benitah/moorkeep`

3. Only after verifying, remove the "downloaded from the internet" mark and extract:

   ```powershell
   Unblock-File .\moorkeep-0.1.1.zip
   Expand-Archive .\moorkeep-0.1.1.zip -DestinationPath .
   ```

4. Preview, then install:

   ```powershell
   powershell -NoProfile -ExecutionPolicy RemoteSigned -File .\moorkeep-0.1.1\scripts\Install.ps1 -DesktopShortcut -WhatIf
   powershell -NoProfile -ExecutionPolicy RemoteSigned -File .\moorkeep-0.1.1\scripts\Install.ps1 -DesktopShortcut
   ```

5. Check the setup:

   ```powershell
   & "$env:LOCALAPPDATA\Programs\Moorkeep\moorkeep.cmd" doctor
   ```

`-ExecutionPolicy RemoteSigned` applies to that one process. Nothing changes your machine or user
policy, and the installed launcher does not pass its process policy on to `claude`. The scripts are
not code-signed, so a Group Policy that requires signed scripts will block them.

## Use

Double-click the **Moorkeep** shortcut, or run `moorkeep.cmd` from the install folder.

| Key | Action | Runs |
| --- | --- | --- |
| Enter | Agent view | `claude agents` |
| N | New session | `claude` |
| C | Continue the latest conversation of the folder | `claude --continue` |
| R | Resume with the native picker | `claude --resume` |
| A | Attach to a background session | `claude attach <id>` |
| P | Change working folder | |
| T | Another Moorkeep tab or window | |
| F | Switch profile (shown when there is more than one) | |
| S | PowerShell with the profile applied | |
| ? / X | Help / exit | |

Command line:

```powershell
$moorkeep = "$env:LOCALAPPDATA\Programs\Moorkeep"
& "$moorkeep\moorkeep.cmd" C:\code\my-app                 # menu in that folder
& "$moorkeep\moorkeep.cmd" --profile work                  # menu under a profile
& "$moorkeep\moorkeep.cmd" doctor
& "$moorkeep\moorkeep.ps1" exec agents --json              # pass-through, same exit code as claude
& "$moorkeep\moorkeep.ps1" --profile work exec --resume    # pass-through under a profile
```

`exec` works only through `moorkeep.ps1`. A `.cmd` file cannot forward arguments safely:
`cmd.exe` re-reads them, so text containing `&`, `|`, `%` or quotes could run commands or arrive
altered. `moorkeep.cmd` therefore refuses `exec`. Never pass untrusted text through any batch file.
From another program, call `powershell -NoProfile -ExecutionPolicy RemoteSigned -File <...>\moorkeep.ps1 exec ...`.

More detail: [usage guide](docs/usage.md).

## Profiles

Without configuration, Moorkeep uses whatever environment it was started with, exactly like running
`claude` yourself. Profiles let one launcher serve separate Claude Code configuration folders:

```powershell
powershell -NoProfile -ExecutionPolicy RemoteSigned -File .\moorkeep-0.1.1\scripts\Install.ps1 `
  -ProfileName work -ConfigDirectory '%USERPROFILE%\.claude-work' -DesktopShortcut -ShortcutName 'Claude (work)'
```

Each profile sets `CLAUDE_CONFIG_DIR` only for the processes Moorkeep starts, and can optionally
remove `ANTHROPIC_*` / `CLAUDE_*` variables that would override that profile's login. See
[configuration](docs/configuration.md). Moorkeep never rotates profiles; use each account within
the terms that apply to it.

## Background sessions in 30 seconds

- `/bg` inside a session: Claude Code moves it to the background and exits. Moorkeep takes the
  window back and opens the agent view once.
- Left arrow on an empty prompt: Claude Code shows the agent view itself. When you leave it,
  Moorkeep returns to its menu and reminds you the session is still running.
- Background sessions do not need any window. They stop if the computer shuts down.

Agent view is evolving; if your version cannot list sessions, the menu says so and everything else
keeps working.

## Update, roll back, uninstall

```powershell
$root = "$env:LOCALAPPDATA\Programs\Moorkeep"
$scripts = "$root\versions\$(Get-Content "$root\current.txt")\scripts"

# Update from a downloaded release (checksum verified before anything is installed)
powershell -NoProfile -ExecutionPolicy RemoteSigned -File "$scripts\Update.ps1" -PackagePath .\moorkeep-X.Y.Z.zip -ChecksumPath .\SHA256SUMS.txt

# Return to the previous version, or put back a shortcut the installer replaced
powershell -NoProfile -ExecutionPolicy RemoteSigned -File "$scripts\Rollback.ps1"
powershell -NoProfile -ExecutionPolicy RemoteSigned -File "$scripts\Rollback.ps1" -RestoreShortcuts

# Remove Moorkeep (add -RemoveUserData to delete its preferences too; -WhatIf previews)
powershell -NoProfile -ExecutionPolicy RemoteSigned -File "$scripts\Uninstall.ps1"
```

There is no automatic update. Uninstalling never touches Claude Code, its configuration folders,
credentials or sessions.

## Known limitations

- Closing the window while a session runs in the foreground ends that process; the conversation
  stays available to resume. Use `/bg` or the left arrow first to keep it working.
- Telling `/bg` apart from the left arrow relies on the age of the new background session
  (15 seconds). If that fails, you only get a notice; press Enter for the agent view.
- If another window creates a background session in the same folder at the same moment, Moorkeep may
  attribute it to the session you just left.
- With an npm-style `claude.cmd`, arguments containing `" & | < > ^ % !` are refused,
  because `cmd.exe` cannot pass them safely. The native `claude.exe` has no such limit.
- A new Windows Terminal tab keeps the profile, its folder and its isolation rules, but gets the
  rest of its environment from Windows Terminal, not from the window you pressed `T` in.
- Windows only. macOS, Linux and WSL are out of scope.

## Troubleshooting

| Symptom | What to do |
| --- | --- |
| "Could not find the claude executable" | Install Claude Code, or set `claudePath` in the [configuration](docs/configuration.md). |
| "Session list unavailable" | Run `claude agents --json` yourself; update Claude Code if it is old. |
| "running scripts is disabled" while installing | Use the commands above as written; check Group Policy if it persists. |
| The window shows an error and waits | Read the message, press a key. `doctor` checks the setup. |
| Claude Code asks you to trust the folder every time | You are in your home folder; press `P` and pick a project. |

## Development and tests

```powershell
.\scripts\dev\Get-DevTools.ps1          # pinned, hash-verified tools in .tools\ (nothing global)
.\scripts\dev\Invoke-Checks.ps1         # syntax, PSScriptAnalyzer, Pester
python -m unittest discover -s tests/E2E -v   # real console, real key presses
```

Tests use a simulated `claude` compiled on the fly: no account, no calls to AI services and no
access to your sessions. See [testing](docs/testing.md), [architecture](docs/architecture.md) and
[design decisions](docs/decisions.md).

## Contributing and security

See [CONTRIBUTING](CONTRIBUTING.md) and the [security policy](SECURITY.md). Please report
vulnerabilities privately.

## How it was built

Moorkeep was developed with AI assistance: the maintainer set the problem, requirements and
acceptance criteria, and an AI coding agent (Claude Code) wrote the code, tests and documentation.
What the project claims is limited to what its tests and [compatibility notes](docs/testing.md)
show.

## License

[MIT](LICENSE)
