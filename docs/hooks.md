# Agent Hooks

`tmux-attention` can install optional agent hooks that call the portable CLI.
The TPM plugin itself does not edit agent configuration files.

Hook installation requires `python3` (used to edit the JSON hook config files
safely). The status marker and CLI do not need it.

## Install

After TPM installs the plugin, the simplest path is setup:

```sh
~/.config/tmux/plugins/tmux-attention/scripts/setup
~/.config/tmux/plugins/tmux-attention/scripts/setup codex
~/.config/tmux/plugins/tmux-attention/scripts/setup claude
```

Setup defaults to Codex hooks, writes a managed status snippet to `~/.tmux.conf`,
and accepts `--reload` to source the config immediately. Use `all` only when you
want both Claude Code and Codex hooks.

Common setup commands:

```sh
~/.config/tmux/plugins/tmux-attention/scripts/setup --reload
~/.config/tmux/plugins/tmux-attention/scripts/setup claude --reload
~/.config/tmux/plugins/tmux-attention/scripts/setup all --status-line catppuccin
~/.config/tmux/plugins/tmux-attention/scripts/setup codex --status-line none
~/.config/tmux/plugins/tmux-attention/scripts/setup all --uninstall
```

To manage only agent hooks, run:

```sh
~/.config/tmux/plugins/tmux-attention/scripts/install-hooks claude
~/.config/tmux/plugins/tmux-attention/scripts/install-hooks codex
~/.config/tmux/plugins/tmux-attention/scripts/install-hooks all
```

For Claude Code, use `/hooks` after installation to verify the installed hooks.
For Codex, open `/hooks` after installation and trust the new hook definitions.

Check what is installed:

```sh
~/.config/tmux/plugins/tmux-attention/scripts/install-hooks --status all
```

`install-hooks --status` reports only entries managed directly by this installer.
If a machine routes hooks through a dispatcher, use `tmux-attention doctor`;
doctor recognizes dispatcher mappings whose handlers invoke `turn-start`,
`turn-active`, and `turn-done` without encouraging a duplicate direct install.

Uninstall only `tmux-attention` managed hook entries:

```sh
~/.config/tmux/plugins/tmux-attention/scripts/install-hooks --uninstall all
```

Print the JSON snippets without editing files:

```sh
~/.config/tmux/plugins/tmux-attention/scripts/install-hooks --print all
```

The installer creates timestamped backups before changing existing files.
Managed hook commands include a `tmux-attention` marker so future installs and
uninstalls update only this plugin's entries.

## Claude Code

Default target:

```text
~/.claude/settings.json
```

Installed hooks:

| Event | Matcher | Command |
|-------|---------|---------|
| `Notification` | `permission_prompt` | `tmux-attention permission-request --source claude` |
| `PostToolUse` | `*` | `tmux-attention permission-finished --source claude` |
| `StopFailure` | none | `tmux-attention blocked` |
| `UserPromptSubmit` | none | `tmux-attention turn-start` |
| `Stop` | none | `tmux-attention turn-done --source claude --reason response_ready` |

Claude idle notifications leave the current marker alone. A permission prompt
shows input immediately. Completing a tool retires Claude’s permission marker.

After installing Claude Code hooks, use `/hooks` in Claude Code to verify the
installed hook definitions. The Claude Code hook menu is read-only; edits are
made in the settings JSON file.

## Codex

Default target:

```text
~/.codex/hooks.json
```

If `CODEX_HOME` is set, the default becomes `$CODEX_HOME/hooks.json`
(`TMUX_ATTENTION_CODEX_HOOKS` still overrides the full path).

Installed hooks:

| Event | Matcher | Command |
|-------|---------|---------|
| `PreToolUse` | `.*` | `tmux-attention turn-active --source codex` |
| `PermissionRequest` | `.*` | `tmux-attention permission-request --source codex` |
| `PostToolUse` | `.*` | `tmux-attention permission-finished --source codex` |
| `UserPromptSubmit` | none | `tmux-attention turn-start` |
| `Stop` | none | `tmux-attention turn-done --source codex --reason response_ready` |

Codex waits five seconds before showing input. Set
`set -g @tmux_attention_permission_delay 0` for immediate alerts, or choose
a whole number of seconds from 1 to 999. The next tool start or completion
cancels the timer and retires a visible Codex permission. A new prompt,
completion, explicit clear, replacement alert or pane owner change invalidates
the timer. The hooks track one outstanding permission per pane. A tool event
from the same agent can therefore dismiss a concurrent request.

### Codex prompt detection

By default, delayed requests in panes running `codex`, `codex-*` or
`codex.exe` wait for a numbered English approval choice. tmux searches the
visible pane internally once per second. Only the match result and marker
identity reach the script. Two consecutive misses clear that same alert.
The watcher stops when another hook cancels or replaces the request.

Use `set -g @tmux_attention_codex_prompt off` for translated or custom menus
that use different wording, or `on` to check a pane running a wrapper.
The default is `auto`. Other commands retain the timer in auto mode.
A zero delay bypasses detection. Claude alerts are unchanged.

When upgrading direct hooks from 0.20, rerun `scripts/install-hooks codex`
and/or `scripts/install-hooks claude` for the agents you use. Dispatcher users
should update their handlers with the commands above and skip direct installation.

After installing Codex hooks, use `/hooks` in Codex to review and trust the
installed hook definitions. Codex skips non-managed hooks until they are
trusted.

`Stop` represents a completed agent turn, not the end of the whole project or
conversation. `turn-done` clears active context and sets the `done` marker
atomically, so the check icon means "response ready." The next
`UserPromptSubmit` clears that marker through `turn-start`.

Codex may continue an overall task after an intermediate `Stop`, including
automatic goal continuations. The next `PreToolUse` calls the idempotent
`turn-active` transition, restoring working context and clearing the premature
completion marker without rewriting state on every tool call.

The `turn-start` hooks first reuse a pane project declared with
`tmux-attention project set <label>`, then derive a label from the pane's Git
branch, repository, or current directory. Include
`#{E:@tmux_attention_context}` in a status module to render the project during a
turn and keep the declared or derived label visible when no agent is running.

## Custom Paths

For tests or custom locations:

```sh
TMUX_ATTENTION_CLAUDE_SETTINGS=/tmp/claude-settings.json \
TMUX_ATTENTION_CODEX_HOOKS=/tmp/codex-hooks.json \
scripts/install-hooks all
```
