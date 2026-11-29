# Usage

## Command line

```
moorkeep.cmd [--profile <name> | --config-dir <folder>] [<folder> | --here]   open the menu
moorkeep.cmd [--profile <name>] doctor                                        check the setup
moorkeep.cmd version | help
moorkeep.ps1 [--profile <name> | --config-dir <folder>] exec <claude args>    run claude (PowerShell)
```

Both files are in `%LOCALAPPDATA%\Programs\Moorkeep`. The installer does not change `PATH`.

Everything after `exec` goes to `claude` in the current folder, and Moorkeep returns claude's exit
code. Use `moorkeep.ps1` for it: `moorkeep.cmd` refuses `exec` because `cmd.exe` re-reads batch
arguments, so they could run commands or arrive altered.

- Inside PowerShell: `& "...\moorkeep.ps1" exec -p 'text with & and %'`. PowerShell's own parsing
  applies to what you type, so quote values; to pass a literal `--`, write `'--'`.
- From another program: `powershell -NoProfile -ExecutionPolicy RemoteSigned -File "...\moorkeep.ps1" exec ...`.
  Arguments arrive exactly as given, and that process policy is not passed on to `claude`.

### Exit codes of Moorkeep itself

| Code | Meaning |
| --- | --- |
| 0 | Normal exit |
| 64 | Unknown or inconsistent launcher option |
| 69 | claude not found or could not start (`doctor`: a check failed) |
| 70 | Unexpected launcher error |
| 72 | Incomplete installation (reported by the shim) |
| 78 | Invalid configuration or unknown profile; nothing was run |

## Working folder

At startup Moorkeep uses, in this order: a folder given on the command line; the folder it was
started from (`--here` forces this); and, when that folder is your home folder, a system folder,
Moorkeep's own folder or the profile's configuration folder, the last folder you used.

Press `P` to choose another: pick a number from the recent list, type or paste a path, or drag a
folder onto the window. Relative paths are relative to the current working folder. Up to nine recent
folders are remembered per profile in `%LOCALAPPDATA%\Moorkeep\state.json`; deleting it is safe.

## Parallel sessions

`T` opens another Moorkeep with the same profile and folder. With Windows Terminal it is a new tab
in the most recently used window (`wt -w 0 new-tab`); without it, a new console window.

## Environment changes

Moorkeep applies a profile only to the processes it starts (claude, the new tab and the `S` shell).
Your user environment is not modified. The `S` shell starts with `-NoProfile` so that a PowerShell
profile script cannot change `CLAUDE_CONFIG_DIR` behind your back.

## Update, roll back and uninstall

See the commands in the [README](../README.md#update-roll-back-uninstall). Details:

- `Update.ps1` copies the package, checks its SHA-256 against `SHA256SUMS.txt`, rejects archive
  entries that would escape the extraction folder, verifies the file manifest, and only then runs the
  new installer. It refuses to downgrade unless you pass `-AllowDowngrade`.
- The installer self-tests the new version before switching to it. The active and the previous
  versions are kept.
- `Rollback.ps1` refuses to switch to a version whose files no longer match their manifest.
- `Uninstall.ps1` deletes only what Moorkeep installed, restores shortcuts it replaced, leaves files
  it does not recognise, and refuses to delete anything if it finds a junction inside its folder.

A checksum from the same release protects against a damaged or swapped download, not against a
compromised release. `gh attestation verify` additionally checks that the package was built by this
repository's release workflow.
