# Why the window closed, and how Moorkeep handles it

## Root cause

The original launcher was a small batch file used as the target of a desktop shortcut:

```bat
claude %*
if not "%ERRORLEVEL%"=="0" pause
```

`/bg` (alias `/background`) moves the conversation to a background session and then ends the
foreground CLI **successfully**. Its own description says it frees the terminal; the CLI prints how
to get back (`claude agents`, `claude attach <id>`) and exits with code 0. This was reproduced with
Claude Code 2.1.332 in a pseudo console. The batch file only paused on a non-zero code, so it ended,
and the console window created for the shortcut closed with it, taking those instructions along.

Nothing was lost: background sessions are run by Claude Code's own supervisor process and do not
need a terminal ([agent view docs](https://code.claude.com/docs/en/agent-view)). The defect was in
the launcher.

The official documentation read for this project did not say what happens to the terminal after
`/bg`, so the behaviour above is an observation of one version, not a guarantee.

## The fix

1. The launcher is a loop. When `claude` returns, the menu comes back, whatever the exit code.
2. Before a foreground run (new, continue, resume) it lists sessions with the documented
   `claude agents --json`, and again after the run.
3. A background session that is new and belongs to the working folder means the session moved.

There are two ways to move a session, and they leave the user in different places:

| Path | What Claude Code does | What Moorkeep should do |
| --- | --- | --- |
| `/bg` | exits immediately | open the agent view |
| Left arrow | shows the agent view itself; exits later | only say the session is still running |

Both end with exit code 0 and a new background session. They differ in *when* the launcher regains
control relative to the creation of that session. `startedAt` of the new entry is the moment it moved
(observed, not documented): after `/bg` it is a few seconds old; after the left-arrow path the user
has already spent time in the agent view. Moorkeep opens the agent view only if it is younger than
15 seconds, and only once per run, so it cannot loop.

## Trade-offs

- **Heuristic instead of a signal.** There is no documented exit status or event for "moved to the
  background". The failure modes are mild: an extra agent view, or a notice instead of one.
- **Documented commands only.** Reading Claude Code's job files would give more detail, but their
  format is not a public interface, so Moorkeep does not read them.
- **A concurrent session in the same folder** can be mistaken for the one you just left.
- If listing fails or is unsupported, detection is skipped and the menu still works.
- `openAgentViewAfterBackground: false` turns the automatic step off.

## A second defect found while testing

While rendering the demo, the menu appeared on top of earlier output. The routine that restores the
terminal after a child sent `ESC[?1049l` (leave the alternate screen) unconditionally. On the Windows
console, that sequence also restores a saved cursor position even when there is no alternate screen,
so the cursor jumped to the top. Saving the position first (`ESC 7`) fixes it. The regression test is
`test_menu_is_written_below_what_the_child_printed`, which failed before the change.
