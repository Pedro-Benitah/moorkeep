# Security policy

## Reporting a vulnerability

Please use GitHub's private vulnerability reporting: **Security → Report a vulnerability** on this
repository. Do not open a public issue for security problems, and never include tokens, keys,
transcripts or other private data in a report.

This is a personal project maintained in spare time. Expect a first answer within about two weeks.
Only the latest release receives fixes.

## What Moorkeep does and does not do

- It starts the unmodified `claude` program with an environment you chose. It does not read, copy or
  transmit credentials, configuration files or transcripts.
- It makes no network requests. Only the development scripts download tools, from pinned URLs, and
  they verify hashes.
- It needs no administrator rights and changes no system or user execution policy.
- The installer, updater and uninstaller only delete inside a folder that carries Moorkeep's marker,
  and refuse to delete through junctions or symbolic links.
- Pass-through (`exec`) goes only through `moorkeep.ps1`. Batch files cannot forward arguments
  safely on Windows, so `moorkeep.cmd` refuses it. Arguments typed after `moorkeep.cmd` (a folder or
  a profile name) are still parsed by `cmd.exe`: never build such a command line from untrusted text.
- Session listing runs next to the `claude` program, not in your project folder. When `claude` is a
  batch file, programs are not looked up in the current folder.

## Review history

Before 0.1.0 a second AI agent, which had not written the code, reviewed it adversarially. It
reproduced command injection through the batch shim, loss of profile isolation in new tabs,
execution of a program planted in a project folder with batch-file installs, and several installer
failures. They were fixed before publication, each with a regression test. This was not an audit by
an independent human reviewer.

## Trust assumptions

- Your user account is trusted. Anyone who can write to the install folder, the configuration file
  or your desktop shortcuts can already run code as you.
- `claude`, PowerShell, `cmd.exe` and Windows Terminal are trusted programs.
- `claudePath` in the configuration is executed as written.
- The scripts are not code-signed. Verify downloads with the published SHA-256 checksum and, ideally,
  `gh attestation verify`.

## Automated checks

CI runs the test suite (including negative security cases: argument injection, hostile session names
and ids, tampered packages, junctions), PSScriptAnalyzer and a gitleaks scan of the full history.
Static analysis here is not a proof of security: CodeQL does not analyse PowerShell and is not used
to claim coverage of this code.
