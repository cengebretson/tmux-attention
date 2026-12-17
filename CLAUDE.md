# tmux-attention contributor guide

See `README.md` for what the plugin does, its parts (TPM plugin, CLI, agent hooks), and setup.

## Orbit integration

Keep the plugin usable without Orbit. The entry point resolves the icon set
at load time. Check auto, orbit and unicode in the same server, including the
working frames, input blink and custom overrides. Orbit owns the font. Test
the Unicode fallback with no client font dependency.

Treat pane state as authoritative. Orbit reads window summaries and pane
options and calls the CLI for marker actions. Validate the ID and expected
snooze deadline before acknowledging, even after a delayed operation.
Keep the eight recent events and the rolling 24-hour history compatible.

## Layout

- `tmux-attention.tmux` — TPM entry: sets default `@tmux_attention_*` options, exports
  the `@tmux_attention_status` format, and installs clear-on-view hooks (all at index
  `[90]` on `after-select-window` / `client-attached` / `client-session-changed` /
  `pane-focus-in`, plus summary refresh on `window-layout-changed`; re-sourcing updates
  each hook in place).
- `scripts/tmux-attention` — POSIX-sh CLI: sets/clears authoritative
  `@agent_pane_attention` state (`input`, `blocked`, `review`, `done`), derives
  backward-compatible window summaries, persists agent-declared project labels
  and optional slugs with `project set`/`project sync`/`project clear`, reads
  branch-matched worktree metadata, maps agent event names to states, `get`/`list`
  in text or JSON, prints status snippets, `doctor [--probe]`, `version`.
- `scripts/history.sh` maintains pane event history and hourly buckets.
- `scripts/clear-after-delay` — schedules the delayed marker clear. No-ops when the
  pane has no marker or `@tmux_attention_clear_on_view` is off; checks the configured states, pane visibility, and marker ID
  at expiry, then refreshes the window summary.
- `scripts/setup` — installs agent hooks (via `install-hooks`) and a managed,
  marker-delimited status snippet in `~/.tmux.conf` (timestamped backups, pruned to five).
- `scripts/install-hooks` — installs/uninstalls/reports Claude Code and Codex hook
  entries (requires python3; entries carry a `# tmux-attention:` marker comment so
  install is idempotent and uninstall is path-independent).
- `docs/hooks.md` — agent hook reference; `docs/future-orc-integration.md` — design notes.

## Tests

Run the integration suite (spins up an isolated tmux server):

```bash
tests/check.sh
```

CI (`.github/workflows/ci.yml`) runs ShellCheck over the scripts/entry/harness and
then the same suite on every push and pull request.

## Pre-commit

`.pre-commit-config.yaml` runs ShellCheck over the scripts/entry/harness and then
the integration suite. Enable it once with `pre-commit install` (requires
[pre-commit](https://pre-commit.com) and `shellcheck` on PATH).

## Versioning and releases

SemVer. The current version lives in `VERSION` and is printable via `tmux-attention version` (read by `scripts/tmux-attention`). Notes are tracked in a Keep a Changelog `CHANGELOG.md`.

**Keep the changelog current:** every user-facing change adds a bullet to the `## [Unreleased]` section of `CHANGELOG.md` in the same commit that makes the change. `git release` promotes and dates that section but does **not** author the notes — write them as work lands.

Cut a release with the maintainer's `git release <x.y.z>` helper (bumps `VERSION`, promotes the changelog `[Unreleased]` section, runs `tests/check.sh`, commits, and tags) — or do those steps by hand. Pushing a `v*` tag triggers `.github/workflows/release.yml`, which re-runs the checks, verifies the tag matches `VERSION`, and publishes a GitHub release from that version's changelog section.
