#!/bin/sh

# Called inside the same tmux command queue as the marker mutation. Only
# canonical pane IDs and internal action labels enter the command text.
history_commands() {
	hist_pane=$1
	hist_action=$2
	case "$hist_pane" in %*[!0-9]*|%|'') return 1 ;; %*) ;; *) return 1 ;; esac
	# Retain one structured receipt per pane for the cross-pane Recent view.
	case "$hist_action" in
		*cleared)
			printf "set-option -pqF -t %s @agent_last_clear '%s\t#{@agent_pane_attention}\t#{@agent_pane_attention_reason}' ; " \
				"$hist_pane" "$(date +%s)"
			;;
		reset)
			printf 'set-option -pqu -t %s @agent_last_clear ; ' "$hist_pane"
			;;
	esac
	case "$hist_action" in
		marked|*cleared|resumed)
			printf 'set-option -pqu -t %s @agent_pane_snooze_until ; ' "$hist_pane"
			;;
	esac
	# Keep the eight CLI slots intact. Before rotating, append the displaced
	# event to one of 25 UTC-hour buckets (both partial hours plus 23 full
	# hours). Orbit applies the exact cutoff using the event's own time.
	if [ "$hist_action" = reset ]; then
		hist_slot=0
		while [ "$hist_slot" -lt 25 ]; do
			printf 'set-option -pqu -t %s @agent_day_%s ; ' "$hist_pane" "$hist_slot"
			hist_slot=$((hist_slot + 1))
		done
	else
		hist_hour=$(($(date +%s) / 3600))
		hist_bucket="@agent_day_$((hist_hour % 25))"
		printf "set-option -pqF -t %s %s '#{?#{m:%s:*,#{%s}},#{%s},%s:}' ; " \
			"$hist_pane" "$hist_bucket" "$hist_hour" "$hist_bucket" "$hist_bucket" "$hist_hour"
		printf "set-option -paqF -t %s %s '#{@agent_history_7}\037' ; " "$hist_pane" "$hist_bucket"
	fi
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
