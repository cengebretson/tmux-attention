#!/bin/sh

# Called inside the same tmux command queue as the marker mutation. Only
# canonical pane IDs and internal action labels enter the command text.
history_commands() {
	hist_pane=$1
	hist_action=$2
	case "$hist_pane" in %*[!0-9]*|%|'') return 1 ;; %*) ;; *) return 1 ;; esac
	hist_slot=7
	while [ "$hist_slot" -gt 0 ]; do
		if [ "$hist_action" = reset ]; then
			printf 'set-option -pqu -t %s @agent_history_%s ; ' "$hist_pane" "$hist_slot"
		else
			printf "set-option -pqF -t %s @agent_history_%s '#{@agent_history_%s}' ; " "$hist_pane" "$hist_slot" "$((hist_slot - 1))"
		fi
		hist_slot=$((hist_slot - 1))
	done
	if [ "$hist_action" = reset ]; then
		printf 'set-option -pqu -t %s @agent_history_0' "$hist_pane"
	else
		printf "set-option -pqF -t %s @agent_history_0 '%s  %s  #{@agent_pane_attention}  source=#{?@agent_pane_attention_source,#{@agent_pane_attention_source},-}  reason=#{?@agent_pane_attention_reason,#{@agent_pane_attention_reason},-}  id=#{@agent_pane_attention_id}'" \
			"$hist_pane" "$(date '+%F %T')" "$hist_action"
	fi
}
