#!/usr/bin/env bash

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Queue load-time tmux commands so everything below is applied by a single
# tmux invocation (";"-separated commands) instead of one process per
# option/hook.
load_batch=()

queue_tmux() {
	if [ "${#load_batch[@]}" -gt 0 ]; then
		load_batch+=(";")
	fi
	load_batch+=("$@")
}

set_default_option() {
	local option="$1"
	local value="$2"

	queue_tmux set-option -goq "$option" "$value"
}

# Detect the paths used by Orbit's installer on the tmux server. Remote
# clients can force either set without installing Orbit on this machine.
orbit_font_installed() {
	local font=OrbitSymbols3-Regular.ttf
	case "$(uname -s)" in
		Darwin) [[ -f "$HOME/Library/Fonts/$font" || -f "/Library/Fonts/$font" ]] ;;
		Linux) [[ -f "${XDG_DATA_HOME:-$HOME/.local/share}/fonts/$font" ||
			-f "$HOME/.fonts/$font" || -f "/usr/local/share/fonts/$font" || -f "/usr/share/fonts/$font" ]] ;;
		*) return 1 ;;
	esac
}

set_default_option @tmux_attention_icon_set auto
case "$(tmux show-option -gqv @tmux_attention_icon_set)" in
	orbit) icon_set=orbit ;;
	auto|'') if orbit_font_installed; then icon_set=orbit; else icon_set=unicode; fi ;;
	*) icon_set=unicode ;;
esac
queue_tmux set-option -gq @tmux_attention_icon_set_resolved "$icon_set"

# Read all current glyphs in one call. Replace shipped values on reload,
# including the old Nerd Font defaults, and leave custom overrides alone.
icon_names=(input blocked review "done" idle snoozed working pinned)
unicode_icons=(ϟ ▲ ◎ ✓ ○ z ✦ ★)
orbit_icons=(󵄖 󵄗 󵄘 󵄙 󵄚 󵄛 󵄀 󵄜)
legacy_icons=(󱐋  󰈈  ○ 󰒲 ✦ ★)
icon_format=''
for name in "${icon_names[@]}"; do
	icon_format+="#{@tmux_attention_icon_$name}"$'\n'
done
{
	for i in "${!icon_names[@]}"; do
		IFS= read -r icon || icon=''
		name=${icon_names[i]}
		case "$icon" in
			''|"${unicode_icons[i]}"|"${orbit_icons[i]}"|"${legacy_icons[i]}")
				if [[ $icon_set == orbit ]]; then icon=${orbit_icons[i]}; else icon=${unicode_icons[i]}; fi
				queue_tmux set-option -gq "@tmux_attention_icon_$name" "$icon"
				;;
		esac
		if [[ $name == input ]]; then input_icon=$icon; fi
	done
} <<< "$(tmux display-message -p "$icon_format")"

set_default_option "@tmux_attention_permission_delay" "5"
set_default_option "@tmux_attention_clear_delay" "4"
set_default_option "@tmux_attention_clear_on_view" "on"
set_default_option "@tmux_attention_clear_states" "input blocked review done"

# Optional tmux 3.8 features. Both are off by default so upgrading the plugin
# never changes how an existing setup behaves.
#
# Working animation: replace the static working icon with a spinner built on
# the #{A/<ticks>:<frames>} modifier. tmux redraws the status line every 100ms
# only while an animated branch is actually rendered, so idle windows cost
# nothing; it is still a redraw per tick per client, which matters on slow
# links such as a phone over mosh.
set_default_option "@tmux_attention_working_animation" "off"
# Orbit Symbols 3.0 Visor sequence. Keep this usable without an Orbit checkout.
orbit_frames="󵅐,󵅑,󵅒,󵅓,󵅔,󵅕,󵅖,󵅗,󵄁,󵄀,󵄂,󵄂,󵄂,󵄀,󵄀,󵄃,󵄃,󵄃,󵄀,󵄀,󵄄,󵄄,󵄄,󵄄,󵄀,󵄀,󵄀,󵄅,󵄅,󵄅,󵅐,󵅑,󵅒,󵅓,󵅔,󵅕,󵅖,󵅗,󵄁,󵄀,󵄎,󵄎,󵄎,󵄀,󵄀,󵄀,󵄆,󵄆,󵄆,󵄆,󵄇,󵄇,󵄈,󵄈,󵄈,󵄀,󵄀,󵄉,󵄉,󵄀"
unicode_frames="✧,✦,✶,✦"
set_default_option "@tmux_attention_working_style" "spinner"
working_frames="$(tmux show-option -gqv @tmux_attention_working_frames)"
case "$working_frames" in
	''|"$unicode_frames"|"$orbit_frames")
		if [[ $icon_set == orbit ]]; then working_frames=$orbit_frames; else working_frames=$unicode_frames; fi
		queue_tmux set-option -gq @tmux_attention_working_frames "$working_frames"
		;;
esac
set_default_option "@tmux_attention_working_frame_ticks" "2"
# Input blink (tmux 3.8): the input icon blinks while a window waits on you,
# on for @tmux_attention_input_on_ticks and off for @tmux_attention_input_off_ticks
# 100ms ticks, so "needs you" stands out from every other state. Static
# otherwise, and no redraws while nothing is waiting.
set_default_option "@tmux_attention_input_animation" "off"
set_default_option "@tmux_attention_input_on_ticks" "5"
set_default_option "@tmux_attention_input_off_ticks" "3"

# Shell done: when an OSC 133 shell command (fish 4+, or any prompt that emits
# OSC 133) runs at least this many seconds in a pane no agent owns, mark the
# pane done on success or blocked on a non-zero exit.
set_default_option "@tmux_attention_shell_done" "off"
set_default_option "@tmux_attention_shell_done_min_seconds" "30"
# PR status: show the current branch's pull request (number, checks, review)
# next to the context. Looked up with `gh` in the background and cached for
# @tmux_attention_pr_ttl seconds, so the status bar never waits on the network.
set_default_option "@tmux_attention_pr_status" "off"
set_default_option "@tmux_attention_pr_ttl" "180"
# Command summary (tmux 3.8): show "⏵ make t 3m" while a shell command runs in
# the current pane, and "✗ make t" after it fails, until the next command.
set_default_option "@tmux_attention_command_summary" "off"
set_default_option "@tmux_attention_command_max" "24"
# Refresh the context on every shell prompt (tmux 3.8 OSC 133), so `cd` and
# `git checkout` update the label right away instead of on the next focus
# change. Costs a couple of git calls per prompt, in the background.
set_default_option "@tmux_attention_refresh_on_prompt" "on"

# tmux_supports_38 reports whether the running server is tmux 3.8 or newer.
# Versions look like "3.8", "3.7c" or "next-3.9"; only the leading
# major.minor matters here.
tmux_supports_38() {
	local version major minor
	version="$(tmux display-message -p '#{version}' 2>/dev/null)"
	version="${version#next-}"
	major="${version%%.*}"
	minor="${version#*.}"
	minor="${minor%%[!0-9]*}"
	case "$major$minor" in
		'' | *[!0-9]*) return 1 ;;
	esac
	[ "$major" -gt 3 ] || { [ "$major" -eq 3 ] && [ "$minor" -ge 8 ]; }
}

if tmux_supports_38; then
	supports_38=1
else
	supports_38=0
fi

set_default_option "@tmux_attention_status" "#{?#{==:#{@agent_attention},input},#{@tmux_attention_icon_input} ,#{?#{==:#{@agent_attention},blocked},#{@tmux_attention_icon_blocked} ,#{?#{==:#{@agent_attention},review},#{@tmux_attention_icon_review} ,#{?#{==:#{@agent_attention},done},#{@tmux_attention_icon_done} ,}}}}"
set_default_option "@tmux_attention_tab_icon" "#{?#{==:#{@agent_attention},input},#{?#{==:#{@tmux_attention_input_animation},on},#{E:@tmux_attention_input_blink},#{@tmux_attention_icon_input}},#{?#{==:#{@agent_attention},blocked},#{@tmux_attention_icon_blocked},#{?#{==:#{@agent_attention},review},#{@tmux_attention_icon_review},#{?#{==:#{@agent_attention},done},#{@tmux_attention_icon_done},#{?#{==:#{@agent_context_active},1},#{?#{==:#{@tmux_attention_working_animation},on},#{E:@tmux_attention_working_spinner},#{@tmux_attention_icon_working}},}}}}}"
# Resolved on every load (not set-if-unset) so frame or tick changes apply on
# reload. Older servers have no A modifier and fall back to the static icon.
if [ "$supports_38" = 1 ]; then
	working_ticks="$(tmux show-option -gqv @tmux_attention_working_frame_ticks 2>/dev/null)"
	if [ "$(tmux show-option -gqv @tmux_attention_working_style 2>/dev/null)" = robot ]; then
		working_ticks=2
		if [[ $icon_set == orbit ]]; then working_frames=$orbit_frames; else working_frames=$unicode_frames; fi
	fi
	case "$working_ticks" in
		'' | *[!0-9]*) working_ticks=2 ;;
	esac
	queue_tmux set-option -gq "@tmux_attention_working_spinner" \
		"#{A/${working_ticks}:$working_frames}"
else
	queue_tmux set-option -gq "@tmux_attention_working_spinner" "#{@tmux_attention_icon_working}"
fi
# The blink frames repeat the configured input icon, then a space of the same
# width, so the tab text does not shift while it blinks.
if [ "$supports_38" = 1 ]; then
	input_on="$(tmux show-option -gqv @tmux_attention_input_on_ticks 2>/dev/null)"
	input_off="$(tmux show-option -gqv @tmux_attention_input_off_ticks 2>/dev/null)"
	case "$input_on" in '' | *[!0-9]* | 0) input_on=5 ;; esac
	case "$input_off" in '' | *[!0-9]* | 0) input_off=3 ;; esac
	input_frames=""
	for ((i = 0; i < input_on; i++)); do input_frames+="${input_icon},"; done
	for ((i = 0; i < input_off; i++)); do input_frames+=" ,"; done
	queue_tmux set-option -gq "@tmux_attention_input_blink" "#{A/1:${input_frames%,}}"
else
	queue_tmux set-option -gq "@tmux_attention_input_blink" "#{@tmux_attention_icon_input}"
fi
# Context label. Prefers the active turn's project, then the idle label derived from the
# window's active pane (ticket key, else repo name, else directory), and only falls back to
# the raw pane directory when the summary has never run for this window. The point of the
# idle tier is that "which ticket is this window" is useful between turns too, not just
# while an agent is mid-turn; @tmux_attention_icon_working still distinguishes the two.
# Activity suffix is opt-in and off by default. A verb changes on every tool call while the
# status bar repaints on status-interval, so what you read is a sample of what the agent was
# doing some seconds ago; the working icon already answers "is something running here". Set
# @tmux_attention_show_activity to "on" if the extra detail is worth that to you.
set_default_option "@tmux_attention_show_activity" "off"
set_default_option "@tmux_attention_activity_suffix" "#{?#{&&:#{==:#{@tmux_attention_show_activity},on},#{!=:#{@agent_context_activity},}}, #{@agent_context_activity},}"
set_default_option "@tmux_attention_project_separator" " · "

set_default_option "@tmux_attention_context" "#{?#{==:#{@agent_context_active},1},#{@agent_context_project}#{E:@tmux_attention_activity_suffix},#{?#{!=:#{@agent_context_idle_project},},#{@agent_context_idle_project},#{b:pane_current_path}}}"

# Details that follow the context label: one slot, chosen by the pane you are
# looking at, so the parts never pile up.
#   agent pane (owned, or mid-turn): its summary phrase, else the branch PR
#   shell pane: the running or failed command, else the branch PR
# Each part leads with the project separator. Kept separate from
# @tmux_attention_context so themes can place, truncate or drop it:
#   #{E:@tmux_attention_context}#{=/40/…:#{E:@tmux_attention_context_details}}
set_default_option "@tmux_attention_command_duration" "#{?#{e|<:#{pane_command_duration},60},#{pane_command_duration}s,#{?#{e|<:#{pane_command_duration},3600},#{e|/:#{pane_command_duration},60}m,#{e|/:#{pane_command_duration},3600}h}}"
set_default_option "@tmux_attention_command_text" "#{?#{&&:#{==:#{@tmux_attention_command_summary},on},#{&&:#{==:#{@agent_pane_owner}#{@agent_pane_context_active},},#{!=:#{@agent_pane_command},}}},#{?#{==:#{pane_command_running},1},#{E:@tmux_attention_project_separator}⏵ #{@agent_pane_command} #{E:@tmux_attention_command_duration},#{?#{&&:#{!=:#{pane_command_status},},#{!=:#{pane_command_status},0}},#{E:@tmux_attention_project_separator}✗ #{@agent_pane_command},}},}"
set_default_option "@tmux_attention_summary_max" "40"
set_default_option "@tmux_attention_pr_text" "#{?#{!=:#{@agent_context_pr},},#{E:@tmux_attention_project_separator}#{@agent_context_pr},}"
set_default_option "@tmux_attention_context_details" "#{?#{||:#{!=:#{@agent_pane_owner},},#{==:#{@agent_pane_context_active},1}},#{?#{!=:#{@agent_pane_summary},},#{E:@tmux_attention_project_separator}#{@agent_pane_summary},#{E:@tmux_attention_pr_text}},#{?#{!=:#{E:@tmux_attention_command_text},},#{E:@tmux_attention_command_text},#{E:@tmux_attention_pr_text}}}"

# Same resolution for window tabs, but falling back to the window name rather than a
# directory, since that is what a tab shows by default. Pair it with
# @tmux_attention_tab_icon in window-status-format. Intermediate formats keep the policy
# readable and let custom themes reuse the context/specificity separately.
set_default_option "@tmux_attention_tab_context" "#{?#{==:#{@agent_context_active},1},#{?#{!=:#{@agent_context_tab_project},},#{@agent_context_tab_project},#{@agent_context_project}},#{?#{!=:#{@agent_context_idle_tab_project},},#{@agent_context_idle_tab_project},#{?#{!=:#{@agent_context_idle_project},},#{@agent_context_idle_project},#{window_name}}}}"
set_default_option "@tmux_attention_tab_specific" "#{?#{==:#{@agent_context_active},1},#{@agent_context_specific},#{@agent_context_idle_specific}}"
set_default_option "@tmux_attention_tab_mode" "preserve"

# Count actionable requests only. A solitary icon already conveys one request.
set_default_option "@tmux_attention_tab_count" '#{?#{e|>:#{@agent_attention_count},1},×#{@agent_attention_count},}'

# Opt in by referencing this flag in a window format. P: evaluates in each
# pane of that window, including inactive splits. Keep the label and icon free
# for the theme and normalize multiple matching panes to a single flag.
set_default_option "@tmux_attention_tab_pinned" '#{?#{P:#{?#{==:#{@orbit_favorite},1},1,}},1,}'
set_default_option "@tmux_attention_tab_pin" '#{?#{E:@tmux_attention_tab_pinned},#{@tmux_attention_icon_pinned},}'
set_default_option "@tmux_attention_tab_separator" " · "
#
# Automatic names always become context. Deliberate names use one of three modes:
# preserve (default) keeps the chosen name; smart appends context only when it is an
# explicit override, Jira key, or linked worktree; compact replaces a chosen name with
# that short, meaningful context; context replaces every chosen name.
# This avoids turning distinct tabs into repeated repo names while still allowing an
# agent window to read "codex · FLYWL-2533" in smart mode or just "FLYWL-2533"
# in compact mode when the context is genuinely specific.
set_default_option "@tmux_attention_tab_label" "#{?automatic-rename,#{E:@tmux_attention_tab_context},#{?#{==:#{@tmux_attention_tab_mode},context},#{E:@tmux_attention_tab_context},#{?#{&&:#{==:#{@tmux_attention_tab_mode},compact},#{==:#{E:@tmux_attention_tab_specific},1}},#{E:@tmux_attention_tab_context},#{?#{&&:#{==:#{@tmux_attention_tab_mode},smart},#{==:#{E:@tmux_attention_tab_specific},1}},#{?#{==:#{window_name},#{E:@tmux_attention_tab_context}},#{window_name},#{window_name}#{E:@tmux_attention_tab_separator}#{E:@tmux_attention_tab_context}},#{window_name}}}}}"

# Re-clear the marker shortly after its pane is actually viewed. Cover every
# way a pane becomes visible: selecting its window (after-select-window), attaching a
# client (client-attached), switching sessions — e.g. jumping with tmux-fzf-jump,
# which uses switch-client (client-session-changed), and focusing a pane in it
# (pane-focus-in, which needs `focus-events on`). All share index 90 so
# re-sourcing updates in place instead of appending duplicates. clear-after-delay
# no-ops when the pane has no marker, so the frequent focus hook stays cheap.
clear_on_view="if -F '#{==:#{@tmux_attention_clear_on_view},on}' 'run-shell -b \"\\\"$CURRENT_DIR/scripts/clear-after-delay\\\" \\\"#{pane_id}\\\"\"'"
for hook in after-select-window client-attached client-session-changed pane-focus-in; do
	queue_tmux set-hook -g "${hook}[90]" "$clear_on_view"
done

# Keep the idle context label current. Without this the label would only be recomputed on a
# turn boundary or a pane kill, so a freshly attached server would show nothing until an
# agent ran. These are the "the user is now looking at something else" events, which is
# exactly when the label needs to be right. Deliberately NOT cached on the pane path: a
# `git checkout` changes the branch without changing the directory, which is the common case
# this feature exists for. Two git calls per event, backgrounded, at human pace.
refresh_context="run-shell -b \"TMUX_ATTENTION_BACKGROUND=1 \\\"$CURRENT_DIR/scripts/tmux-attention\\\" refresh --target \\\"#{window_id}\\\" >/dev/null 2>&1 || true\""
for hook in after-select-window client-attached client-session-changed pane-focus-in; do
	queue_tmux set-hook -g "${hook}[91]" "$refresh_context"
done

# Layout events run in the affected window, even when a background split
# exits normally. Compare pane IDs to avoid a Git refresh on every resize.
queue_tmux set-hook -gu 'after-kill-pane[90]'
layout_gate='#{!=:#{@agent_summary_panes},#{P:#{pane_id}}}'
queue_tmux set-hook -g 'window-layout-changed[90]' "if -F '$layout_gate' '$refresh_context'"

# Both the view timer and the next command recognize only our shell warning.
queue_tmux set-option -g @_tmux_attention_shell_failure '#{==:#{@agent_pane_attention}:#{@agent_pane_attention_source}:#{@agent_pane_attention_reason},blocked:shell:command_failed}'

# Long shell commands (tmux 3.8 OSC 133 events). The format gate keeps the hook
# free for short commands and agent-owned panes, so run-shell only spawns when a
# marker will actually be written. pane_command_status/duration describe the
# command that just finished in the hook's pane.
if [ "$supports_38" = 1 ]; then
	# A command finishing must not overwrite a pending agent alert or snooze.
	shell_free="#{&&:#{==:#{@agent_pane_snooze_until},},#{||:#{==:#{@agent_pane_attention},},#{==:#{@agent_pane_attention_source},shell}}}"
	shell_done_gate="#{&&:#{==:#{@tmux_attention_shell_done},on},#{&&:#{==:#{@agent_pane_owner},},#{e|>=:#{pane_command_duration},#{@tmux_attention_shell_done_min_seconds}}}}"
	shell_done_run="run-shell -b \"\\\"$CURRENT_DIR/scripts/tmux-attention\\\" #{?#{==:#{pane_command_status},0},done,blocked} --target \\\"#{pane_id}\\\" --source shell --reason #{?#{==:#{pane_command_status},0},command_finished,command_failed} >/dev/null 2>&1 || true\""
	queue_tmux set-hook -g "pane-command-finished[90]" "if -F '#{&&:$shell_free,$shell_done_gate}' '$shell_done_run'"

	# Command summary: forget the previous command synchronously (so a command
	# that ends before the background read cannot inherit the old name), then
	# capture the new one in the background.
	command_gate="#{&&:#{==:#{@tmux_attention_command_summary},on},#{==:#{@agent_pane_owner}#{@agent_pane_context_active},}}"
	command_run="run-shell -b \"\\\"$CURRENT_DIR/scripts/tmux-attention\\\" command-start --target \\\"#{pane_id}\\\" >/dev/null 2>&1 || true\""
	# Capture the marker ID at command start, before the background ack.
	# The CLI compares the ID and snooze deadline again inside tmux.
	failure_gate="#{&&:#{E:@_tmux_attention_shell_failure},#{&&:$shell_free,#{==:#{@agent_pane_owner},}}}"
	failure_ack="run-shell -b \"\\\"$CURRENT_DIR/scripts/tmux-attention\\\" ack --target \\\"#{pane_id}\\\" --marker-id #{q:@agent_pane_attention_id} --expect-until 0 >/dev/null 2>&1 || true\""
	queue_tmux set-hook -g "pane-command-started[90]" "set-option -pq -t '#{pane_id}' @agent_pane_command '' ; if -F '$failure_gate' '$failure_ack' ; if -F '$command_gate' '$command_run'"

	prompt_gate="#{==:#{@tmux_attention_refresh_on_prompt},on}"
	prompt_run="run-shell -b \"TMUX_ATTENTION_BACKGROUND=1 \\\"$CURRENT_DIR/scripts/tmux-attention\\\" refresh --target \\\"#{window_id}\\\" >/dev/null 2>&1 || true\""
	queue_tmux set-hook -g "pane-shell-prompt[90]" "if -F '$prompt_gate' '$prompt_run'"
fi

tmux "${load_batch[@]}"
