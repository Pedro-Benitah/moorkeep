# Configuration

File: `%APPDATA%\Moorkeep\config.json` (override with the `MOORKEEP_CONFIG` environment variable).
It is optional. A complete example is in [config.example.json](config.example.json).

If the file exists but is invalid, Moorkeep reports the problem and runs nothing. It never falls
back to defaults silently, because that could start `claude` under a different profile.

| Setting | Type | Default | Meaning |
| --- | --- | --- | --- |
| `schemaVersion` | number | required | Must be `1`. |
| `defaultProfile` | string | first profile | Used when no `--profile` is given. |
| `profiles` | object | one `default` profile | Names: 1-32 letters, digits, `-`, `_`. |
| `openAgentViewAfterBackground` | boolean | `true` | Open the agent view after `/bg`. |
| `claudePath` | string | `null` | Absolute path to `claude.exe` (or `.cmd`/`.bat`). Never replaced by another binary. |
| `language` | string | `auto` | `auto`, `en` or `pt-BR`. |

## Profile settings

| Setting | Value | Effect on processes Moorkeep starts |
| --- | --- | --- |
| `configDir` | omitted or `null` | `CLAUDE_CONFIG_DIR` is inherited unchanged. |
| | `"default"` | `CLAUDE_CONFIG_DIR` is removed, so Claude Code uses its default location. |
| | a folder | `CLAUDE_CONFIG_DIR` is set to it. `~` and `%VARIABLES%` are expanded. |
| `removeEnvironment` | list | Removes those variables. Only `ANTHROPIC_*` and `CLAUDE_*` names are accepted. |

Setting `CLAUDE_CONFIG_DIR` to the default folder is not necessarily the same as leaving it unset,
which is why `"default"` removes the variable.

`removeEnvironment` is empty by default: Moorkeep does not restrict any authentication method.
Use it when a variable set on your machine, such as `ANTHROPIC_API_KEY`, would take precedence over
the login stored in a profile. `Install.ps1 -IsolateAuthEnvironment` fills it with common
authentication and provider variables. It does not override anything Claude Code reads from its own
settings files.

Moorkeep never creates, reads or writes anything inside a Claude Code configuration folder. If the
folder does not exist yet, Claude Code creates it and may ask you to sign in.

`--config-dir <folder>` selects a folder for one run. If a configured profile uses the same folder,
its `removeEnvironment` list also applies.
