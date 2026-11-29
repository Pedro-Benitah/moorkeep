# Changelog

All notable changes are listed here. The project follows [Semantic Versioning](https://semver.org/).
While the version is below 1.0.0, minor releases may change the configuration or command line.

## [0.1.1] - 2026-11-29

### Fixed

- `-WhatIf` previews of `Install.ps1`, `Update.ps1` and `Rollback.ps1` failed in Windows PowerShell 5.1
  when they verified file hashes. Nothing was changed by the failed previews. In 0.1.0, run the
  install command without `-WhatIf`. The tests now run previews as a separate `powershell -File`
  process, as the documentation does.

## [0.1.0] - 2026-11-29

First public release.

### Added

- Persistent menu that regains the terminal after `claude` exits.
- Detection of sessions moved to the background, opening the native agent view after `/bg`.
- Agent view, new, continue, resume and attach actions using documented `claude` commands.
- Working folder selection with a per-profile recent list.
- Parallel sessions in Windows Terminal tabs, with a new-window fallback.
- Profiles mapped to `CLAUDE_CONFIG_DIR`, with optional removal of `ANTHROPIC_*` / `CLAUDE_*` variables.
- `exec` direct mode (through `moorkeep.ps1`) and `doctor` diagnostics.
- English and Brazilian Portuguese interface.
- Per-user installer with preview, shortcut backup, checksum-verified updater, rollback and uninstaller.
- Pester, PSScriptAnalyzer and pseudo console tests with a simulated `claude`.

### Fixed (relative to the private prototype)

- The window closed after `/bg`.
- The menu could be drawn over earlier output after a session ended.
- `powershell -File` split pass-through arguments such as `-d:filter`.
- The launcher's execution policy and a foreign `PSModulePath` leaked between processes.

### Known limitations

See [the README](README.md#known-limitations).
