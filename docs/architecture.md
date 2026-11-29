# Architecture

```
desktop shortcut / terminal
        |
        v
moorkeep.cmd  (stable shim in the install folder: reads current.txt, pauses on failure)
        |
        v
versions\<x.y.z>\moorkeep.ps1  (entry point: exact argument list, top-level error handling)
        |
        v
Moorkeep module
  App.ps1            command line, profile selection, doctor
  UI\Menu.ps1        menu loop and actions; all input behind two functions
  Core\Claude.ps1    find claude, list sessions, detect a background move
  Core\Config.ps1    configuration schema, profile -> environment changes
  Core\Workspace.ps1 folders and recent list
  Core\Terminal.ps1  Windows Terminal tab / new window, terminal reset
  Core\Process.ps1   argument quoting, scoped environment, Ctrl+C, safe PATH search
        |
        v
claude (official, unmodified)  <- configuration, authentication and sessions stay here
```

## Boundaries

- **Moorkeep owns** `%LOCALAPPDATA%\Programs\Moorkeep` (program), `%APPDATA%\Moorkeep`
  (configuration) and `%LOCALAPPDATA%\Moorkeep` (recent folders).
- **Claude Code owns** everything under its configuration folder. Moorkeep only decides which
  `CLAUDE_CONFIG_DIR` a child process sees.
- **Untrusted input**: command-line arguments, configuration file, typed paths, folder names and the
  output of `claude agents --json` (session names are generated from conversation content). Session
  ids are validated before reuse; displayed text has control and format characters removed.

## Process handling

- Arguments are quoted by Moorkeep because Windows PowerShell 5.1 drops empty arguments and mangles
  embedded quotes. `powershell -File` also splits arguments such as `-d:filter`, so the entry point
  reads the original command line.
- Batch-file targets (npm shims) go through `cmd.exe`; arguments it cannot carry safely are
  refused, and programs are not looked up in the current folder.
- The installed `moorkeep.cmd` is for the shortcut and the menu. It does not inspect or forward
  arbitrary arguments: `exec` goes through `moorkeep.ps1`.
- Session queries run in the folder of `claude`, never in the project folder.
- A new tab or window receives the profile name, the effective configuration folder and the
  launcher's own configuration paths as arguments.
- Children are attached to the same console without redirection. While one runs, a console control
  handler makes the launcher ignore Ctrl+C; the child still receives it.
- The environment is changed only around process creation and always restored.
- The shim has to start PowerShell with a process execution policy and without an inherited
  `PSModulePath`. Both would otherwise leak into `claude` and its tools. The caller's policy value is
  restored for every child; the original `PSModulePath` only for `claude`, because PowerShell children
  need a clean one.

## Installation layout

```
%LOCALAPPDATA%\Programs\Moorkeep\
  .moorkeep-install     marker: uninstall refuses folders without it
  moorkeep.cmd          shim for shortcut and menu; rewritten only if its content changes
  moorkeep.ps1          stable PowerShell entry point (pass-through)
  current.txt           active version
  previous.txt          rollback target
  versions\<x.y.z>\     program files + files.sha256
  backups\              shortcuts that were replaced
  install.json          shortcuts created or replaced
```

An update stages the new version, self-tests it, renames it into place and then swaps `current.txt`.
Activation is all or nothing: if the installed launcher does not start, the entry points, both
pointers and any replaced folder are restored.
Windows PowerShell has already read the running scripts, so open windows keep working on their
version. `cmd.exe` reads a batch file while executing it, which is why the shim stays stable.
