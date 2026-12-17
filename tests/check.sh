#!/bin/sh

set -eu

# Agent shells may export their pane-owner identity. The suite controls owner
# identity explicitly, so ambient state must not change its no-owner cases.
unset TMUX_ATTENTION_OWNER

ROOT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
REAL_TMUX="$(command -v tmux)"
TMP_BIN="$(mktemp -d "${TMPDIR:-/tmp}/tmux-attention-bin.XXXXXX")"
SOCKET_PATH="$TMP_BIN/tmux.sock"

cleanup() {
	"$REAL_TMUX" -S "$SOCKET_PATH" kill-server >/dev/null 2>&1 || true
	rm -rf "$TMP_BIN"
}

trap cleanup EXIT INT TERM

pass() {
	printf 'ok - %s\n' "$1"
}

fail() {
	printf 'not ok - %s\n' "$1" >&2
	exit 1
}

assert_eq() {
	expected="$1"
	actual="$2"
	label="$3"

	if [ "$actual" = "$expected" ]; then
		pass "$label"
	else
		printf 'expected: %s\nactual:   %s\n' "$expected" "$actual" >&2
		fail "$label"
	fi
}

assert_contains() {
	needle="$1"
	haystack="$2"
	label="$3"

	case "$haystack" in
		*"$needle"*)
			pass "$label"
			;;
		*)
			printf 'missing: %s\nfrom:    %s\n' "$needle" "$haystack" >&2
			fail "$label"
			;;
	esac
}

assert_not_contains() {
	needle="$1"
	haystack="$2"
	label="$3"

	case "$haystack" in
		*"$needle"*)
			printf 'unexpected: %s\nin:         %s\n' "$needle" "$haystack" >&2
			fail "$label"
			;;
		*)
			pass "$label"
			;;
	esac
}

tmux_test() {
	"$REAL_TMUX" -S "$SOCKET_PATH" "$@"
}

# wait_for_window_option polls a window option until it equals the expected
# value or about five seconds pass, then prints what it last saw.
wait_for_window_option() {
	_tries=0
	_seen=""
	while [ "$_tries" -lt 50 ]; do
		_seen="$(tmux_test show-options -wqv -t "$1" "$2")"
		[ "$_seen" = "$3" ] && break
		_tries=$((_tries + 1))
		sleep 0.1
	done
	printf '%s' "$_seen"
}

cat >"$TMP_BIN/tmux" <<EOF
#!/bin/sh
if [ "\${FAIL_WAKE_TIMER:-}" = 1 ] && [ "\$1" = run-shell ] && [ "\$2" = -b ]; then exit 1; fi
exec "$REAL_TMUX" -S "$SOCKET_PATH" "\$@"
EOF
chmod +x "$TMP_BIN/tmux"

PATH="$TMP_BIN:$PATH"
export PATH

tmux_test -f /dev/null new-session -d -s tmux-attention-test

sh -n "$ROOT_DIR/scripts/tmux-attention"
pass "scripts/tmux-attention has valid sh syntax"

sh -n "$ROOT_DIR/scripts/clear-after-delay"
pass "scripts/clear-after-delay has valid sh syntax"

sh -n "$ROOT_DIR/scripts/install-hooks"
pass "scripts/install-hooks has valid sh syntax"

sh -n "$ROOT_DIR/scripts/setup"
pass "scripts/setup has valid sh syntax"

bash -n "$ROOT_DIR/tmux-attention.tmux"
pass "tmux-attention.tmux has valid bash syntax"

# Exercise fresh detection, forced modes and migration on one running server.
load_icons() {
	HOME="$TMP_BIN/icon-home" XDG_DATA_HOME="$TMP_BIN/icon-data" "$ROOT_DIR/tmux-attention.tmux"
}
icons() {
	tmux_test display-message -p '#{@tmux_attention_icon_input}#{@tmux_attention_icon_blocked}#{@tmux_attention_icon_review}#{@tmux_attention_icon_done}#{@tmux_attention_icon_idle}#{@tmux_attention_icon_snoozed}#{@tmux_attention_icon_working}#{@tmux_attention_icon_pinned}'
}
orbit_icons='󵄖󵄗󵄘󵄙󵄚󵄛󵄀󵄜'
unicode_icons='ϟ▲◎✓○z✦★'
tmux_test set-option -g @tmux_attention_icon_blocked ""
load_icons
assert_eq auto "$(tmux_test show-option -gqv @tmux_attention_icon_set)" "automatic icon selection by default"
tmux_test set-option -g @tmux_attention_icon_set orbit
load_icons
assert_eq "$orbit_icons" "$(icons)" "remote Orbit override replaces all eight icons"
assert_contains '󵅐,󵅑' "$(tmux_test show-option -gqv @tmux_attention_working_frames)" "Orbit uses Visor frames"
for font_dir in "$TMP_BIN/icon-home/Library/Fonts" "$TMP_BIN/icon-data/fonts"; do
	mkdir -p "$font_dir"
	touch "$font_dir/OrbitSymbols3-Regular.ttf"
done
tmux_test set-option -g @tmux_attention_icon_set unicode
load_icons
assert_eq "$unicode_icons" "$(icons)" "Unicode override with Orbit installed"
assert_eq '✧,✦,✶,✦' "$(tmux_test show-option -gqv @tmux_attention_working_frames)" "Unicode restores portable frames"
tmux_test set-option -g @tmux_attention_icon_set auto
load_icons
assert_eq "$orbit_icons" "$(icons)" "auto detects the installed font"
assert_contains '󵄖' "$(tmux_test display-message -p '#{E:@tmux_attention_icon_input}')" "Orbit input icon resolves"
mv "$TMP_BIN/icon-home" "$TMP_BIN/saved-icon-home"
mv "$TMP_BIN/icon-data" "$TMP_BIN/saved-icon-data"
load_icons
if [ "$(tmux_test show-option -gqv @tmux_attention_icon_set_resolved)" = unicode ]; then
	assert_eq "$unicode_icons" "$(icons)" "auto falls back after removing the user font"
fi
tmux_test set-option -g @tmux_attention_icon_set unicode
"$ROOT_DIR/tmux-attention.tmux"

assert_eq "4" "$(tmux_test show-option -gqv @tmux_attention_clear_delay)" "default clear delay is set"
assert_eq "on" "$(tmux_test show-option -gqv @tmux_attention_clear_on_view)" "default clear-on-view is set"

status="$(tmux_test show-option -gqv @tmux_attention_status)"
assert_contains "@agent_attention" "$status" "status format reads @agent_attention"
assert_contains "@tmux_attention_icon_blocked" "$status" "status format uses configurable icons"
tab_icon="$(tmux_test show-option -gqv @tmux_attention_tab_icon)"
assert_contains "@agent_attention" "$tab_icon" "tab icon prioritizes attention state"
assert_contains "@agent_context_active" "$tab_icon" "tab icon reads active agent state"
assert_contains "@tmux_attention_icon_working" "$tab_icon" "tab icon uses configurable working icon"
context_status="$(tmux_test show-option -gqv @tmux_attention_context)"
assert_contains "@agent_context_active" "$context_status" "context format reads active agent state"
assert_contains "pane_current_path" "$context_status" "context format falls back to pane current path"
assert_eq "preserve" "$(tmux_test show-option -gqv @tmux_attention_tab_mode)" "tab mode preserves deliberate names by default"
assert_eq " · " "$(tmux_test show-option -gqv @tmux_attention_project_separator)" "project slug separator has a readable default"
assert_contains "@tmux_attention_tab_specific" "$(tmux_test show-option -gqv @tmux_attention_tab_label)" "tab label supports specific smart context"

assert_contains "after-select-window[90]" "$(tmux_test show-hook -g after-select-window)" "after-select-window hook is installed at stable index"
assert_contains "client-attached[90]" "$(tmux_test show-hook -g client-attached)" "client-attached hook is installed at stable index"
# switch-client (e.g. tmux-fzf-jump) fires neither of the above; these cover it.
assert_contains "client-session-changed[90]" "$(tmux_test show-hook -g client-session-changed)" "client-session-changed hook is installed at stable index"
assert_contains "pane-focus-in[90]" "$(tmux_test show-hook -g pane-focus-in)" "pane-focus-in hook is installed at stable index"
assert_contains "window-layout-changed[90]" "$(tmux_test show-hook -g window-layout-changed)" "layout refresh hook is installed at stable index"

# clear-after-delay no-ops on a pane with no marker (so frequent focus hooks
# don't spawn a sleep). With a marker set, it schedules the clear.
nomark_pane="$(tmux_test display-message -p '#{pane_id}')"
tmux_test set-option -p -t "$nomark_pane" @agent_pane_attention ''
nomark_rc=0
"$ROOT_DIR/scripts/clear-after-delay" "$nomark_pane" >/dev/null 2>&1 || nomark_rc=$?
assert_eq "0" "$nomark_rc" "clear-after-delay exits cleanly when no marker is set"

pane="$(tmux_test display-message -p '#{pane_id}')"
target_pane="$(tmux_test new-window -d -P -F '#{pane_id}' -n target)"
other_pane="$(tmux_test split-window -d -t "$target_pane" -P -F '#{pane_id}')"

# Use the actual window-status expansion path, including multiple windows.
pin_flag() {
	tmux_test display-message -p -t "$1" '#{E:@tmux_attention_tab_pinned}'
}
assert_eq "" "$(pin_flag "$target_pane")" "pin is absent without Orbit"
tmux_test set-option -pt "$other_pane" @orbit_favorite 1
tmux_test set-option -g @tmux_attention_icon_pinned PIN
assert_eq "PIN" "$(tmux_test display-message -pt "$target_pane" '#{E:@tmux_attention_tab_pin}')" "custom pin renders for an inactive split"
tmux_test set-option -g @tmux_attention_icon_pinned "★"
assert_eq "1" "$(pin_flag "$target_pane")" "pin includes an inactive split"
assert_eq "" "$(pin_flag "$pane")" "pins are scoped to their window"
tmux_test set-option -pt "$target_pane" @orbit_favorite 1
assert_eq "1" "$(pin_flag "$target_pane")" "two pinned panes produce one flag"
tmux_test set-option -pt "$other_pane" @orbit_favorite 0
assert_eq "1" "$(pin_flag "$other_pane")" "one remaining pin keeps the flag"
tmux_test set-option -pt "$target_pane" @orbit_favorite 0
assert_eq "" "$(pin_flag "$target_pane")" "unpin removes the window flag"
tmux_test set-option -put "$other_pane" @orbit_favorite
tmux_test set-option -put "$target_pane" @orbit_favorite

tmux_test set-option -gq @tmux_attention_clear_delay "1"
tmux_test set-option -p -t "$pane" @agent_pane_attention input
tmux_test set-option -p -t "$pane" @agent_pane_attention_updated_at "$(date +%s)"
"$ROOT_DIR/scripts/clear-after-delay" "$pane"
tmux_test set-option -p -t "$pane" @agent_pane_attention blocked
sleep 2
assert_eq "blocked" "$(tmux_test show-options -pqv -t "$pane" @agent_pane_attention)" "stale delayed clear does not erase a newer pane marker"
assert_not_contains "returned 1" "$(tmux_test show-messages)" "stale delayed clear does not emit a tmux command failure"
tmux_test set-option -gqu @tmux_attention_clear_delay

# With clear-on-view disabled, a set marker must persist: clear-after-delay
# (used by both the focus hooks and the CLI's post-set path) should no-op.
tmux_test set-option -gq @tmux_attention_clear_on_view "off"
tmux_test set-option -gq @tmux_attention_clear_delay "1"
tmux_test set-option -p -t "$pane" @agent_pane_attention review
"$ROOT_DIR/scripts/clear-after-delay" "$pane"
sleep 2
assert_eq "review" "$(tmux_test show-options -pqv -t "$pane" @agent_pane_attention)" "clear-on-view off keeps the pane marker in place"
tmux_test set-option -p -t "$pane" @agent_pane_attention ''
tmux_test set-option -gqu @tmux_attention_clear_delay
tmux_test set-option -gq @tmux_attention_clear_on_view "on"

# Attach a control client to a grouped session so visibility must be checked
# across sessions. Exercise the same expiry command used by the timer.
mirror="attention-view-test"
tmux_test new-session -d -s "$mirror" -t tmux-attention-test
tmux_test select-window -t "$mirror:0"
mkfifo "$TMP_BIN/client-input"
exec 9<>"$TMP_BIN/client-input"
"$REAL_TMUX" -S "$SOCKET_PATH" -C attach -t "$mirror" <&9 >"$TMP_BIN/client-output" &
client_pid=$!
i=0
while [ "$(tmux_test display-message -p -t "$mirror" '#{session_attached}')" = 0 ]; do
	i=$((i + 1)); [ "$i" -lt 50 ] || fail "control client did not attach"
	sleep 0.1
done
tmux_test set-option -g @tmux_attention_clear_states 'review done'
tmux_test set-option -g @tmux_attention_clear_delay 60
marker_cli="$ROOT_DIR/scripts/tmux-attention"

# The foreground window must not determine which summary is repaired.
survivor="$(tmux_test new-window -dP -F '#{pane_id}' -n lifecycle 'sleep 180')"
leaving="$(tmux_test split-window -dP -F '#{pane_id}' -t "$survivor" sh -c 'read -r line')"
"$marker_cli" review --target "$survivor" --reason inspect
"$marker_cli" input --target "$leaving" --reason approve
"$marker_cli" input --target "$leaving" --reason approve
tmux_test set-option -pt "$leaving" @agent_pane_owner codex-private-test
why="$(FZF_PREVIEW_COLUMNS=70 "$marker_cli" why --target "$leaving")"
assert_contains "lifecycle / " "$why" "history identifies the split"
assert_contains "Codex" "$why" "history identifies the agent"
assert_not_contains "private-test" "$why" "history does not expose the owner"
assert_contains "approve  ×2" "$why" "preview groups repeated requests"
assert_eq "1" "$(printf '%s\n' "$why" | grep -c approve)" "preview shows one row per run"
assert_eq "2" "$("$marker_cli" why --target "$leaving" | grep -c 'reason=approve')" "full history keeps both generations"
tmux_test send-keys -t "$leaving" Enter
assert_eq "review" "$(wait_for_window_option "$survivor" @agent_attention review)" "normal exit restores the surviving request"
assert_eq "1" "$(tmux_test show-option -wqv -t "$survivor" @agent_attention_count)" "normal exit updates the count"
leaving="$(tmux_test split-window -dP -F '#{pane_id}' -t "$survivor" 'sleep 180')"
"$marker_cli" "done" --target "$leaving"
assert_eq "1" "$(tmux_test show-option -wqv -t "$survivor" @agent_attention_count)" "done does not inflate the count"
"$marker_cli" blocked --target "$leaving"
tmux_test kill-pane -t "$leaving"
assert_eq "review" "$(wait_for_window_option "$survivor" @agent_attention review)" "background kill restores the surviving request"
destination="$(tmux_test new-window -dP -F '#{pane_id}' -n destination 'sleep 180')"
leaving="$(tmux_test split-window -dP -F '#{pane_id}' -t "$survivor" 'sleep 180')"
"$marker_cli" input --target "$leaving"
tmux_test move-pane -d -s "$leaving" -t "$destination"
assert_eq "review" "$(wait_for_window_option "$survivor" @agent_attention review)" "moving a request repairs the old window"
assert_eq "input" "$(wait_for_window_option "$destination" @agent_attention input)" "moving a request updates the new window"
tmux_test kill-window -t "$destination"
tmux_test kill-window -t "$survivor"

expire="$ROOT_DIR/scripts/clear-after-delay"
"$marker_cli" blocked --target "$pane" --source shell --reason command_failed
"$expire" "$pane"
id="$(tmux_test show-option -pqv -t "$pane" @agent_pane_attention_id)"
view="$(tmux_test show-option -pqv -t "$pane" @agent_pane_view_id)"
[ -n "$view" ] || fail "shell failure must start a view timer"
"$expire" "$pane" "$id" "$view"
assert_eq "" "$(tmux_test show-option -pqv -t "$pane" @agent_pane_attention)" "done policy clears a viewed shell failure"
"$marker_cli" blocked --target "$pane" --source codex --reason command_failed
id="$(tmux_test show-option -pqv -t "$pane" @agent_pane_attention_id)"
"$expire" "$pane" "$id" "$(tmux_test show-option -pqv -t "$pane" @agent_pane_view_id)"
assert_eq blocked "$(tmux_test show-option -pqv -t "$pane" @agent_pane_attention)" "blocked persists while viewed"
"$marker_cli" review --target "$pane"
old="$(tmux_test show-option -pqv -t "$pane" @agent_pane_attention_id)"
"$marker_cli" review --target "$pane"
id="$(tmux_test show-option -pqv -t "$pane" @agent_pane_attention_id)"
[ -n "$id" ] && [ "$old" != "$id" ] || fail "marker IDs must change with each write"
"$expire" "$pane" "$old"
assert_eq review "$(tmux_test show-option -pqv -t "$pane" @agent_pane_attention)" "replacement survives stale timer"
assert_contains "ignored timer $old; kept" "$("$marker_cli" why --target "$pane")" "history explains stale timer"
view="$(tmux_test show-option -pqv -t "$pane" @agent_pane_view_id)"
tmux_test select-window -t "$mirror:1"
"$expire" "$pane" "$id" "$view"
assert_eq review "$(tmux_test show-option -pqv -t "$pane" @agent_pane_attention)" "a quick visit leaves the marker intact"
tmux_test select-window -t "$mirror:0"
"$expire" "$pane"
first_view="$(tmux_test show-option -pqv -t "$pane" @agent_pane_view_id)"
[ -n "$first_view" ] || fail "missing view ID"
tmux_test select-window -t "$mirror:1"
tmux_test select-window -t "$mirror:0"
"$expire" "$pane"
"$expire" "$pane" "$id" "$first_view"
assert_eq review "$(tmux_test show-option -pqv -t "$pane" @agent_pane_attention)" "a previous visit cannot clear a returning pane"
tmux_test set-option -g @tmux_attention_clear_delay 1
tmux_test select-window -t "$mirror:0"
"$expire" "$pane"
sleep 2
assert_eq "" "$(tmux_test show-option -pqv -t "$pane" @agent_pane_attention)" "viewed review clears after the delay"
assert_contains "view timer cleared  review" "$("$marker_cli" why --target "$pane")" "history explains automatic clear"
tmux_test set-option -g @tmux_attention_clear_delay 60
"$marker_cli" review --target "$pane"
id="$(tmux_test show-option -pqv -t "$pane" @agent_pane_attention_id)"
"$marker_cli" snooze --target "$pane" --marker-id "$id" --minutes 5
deadline="$(tmux_test show-option -pqv -t "$pane" @agent_pane_snooze_until)"
assert_contains "\"marker_id\":\"$id\",\"snooze_until\":\"$deadline\"" "$("$marker_cli" list --format json)" "list identifies snoozed requests"
tmux_test set-option -g @tmux_attention_clear_delay 1
"$marker_cli" wake --target "$pane" --marker-id "$id" --until "$deadline"
assert_eq "" "$(wait_for_window_option "$pane" @agent_attention "")" "resumed review clears while pane stays visible"
assert_eq "" "$(tmux_test show-option -pqv -t "$pane" @agent_pane_attention)" "resumed marker cleared at pane level"
tmux_test detach-client -s "$mirror"
wait "$client_pid" || true
exec 9>&-
tmux_test kill-session -t "$mirror"
tmux_test set-option -g @tmux_attention_clear_states 'input blocked review done'
tmux_test set-option -g @tmux_attention_clear_delay 4

TMUX_PANE="$pane" "$ROOT_DIR/scripts/tmux-attention" blocked
assert_eq "blocked" "$(tmux_test show-options -pqv -t "$pane" @agent_pane_attention)" "CLI sets pane-local blocked state"
assert_eq "blocked" "$(tmux_test show-window-option -t "$pane" -v @agent_attention)" "CLI derives blocked window summary"

TMUX_PANE="$pane" "$ROOT_DIR/scripts/tmux-attention" review
assert_eq "review" "$(tmux_test show-options -pqv -t "$pane" @agent_pane_attention)" "CLI sets pane-local review state"

TMUX_PANE="$pane" "$ROOT_DIR/scripts/tmux-attention" clear
assert_eq "" "$(tmux_test show-options -pqv -t "$pane" @agent_pane_attention)" "CLI clears pane-local state"
assert_eq "" "$(tmux_test show-window-option -t "$pane" -v @agent_attention)" "CLI clears derived window summary"

TMUX_PANE= "$ROOT_DIR/scripts/tmux-attention" blocked --target "$target_pane"
assert_eq "blocked" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention)" "CLI sets pane state on explicit target without TMUX_PANE"

"$ROOT_DIR/scripts/tmux-attention" --target "$target_pane" clear
assert_eq "" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention)" "CLI clears explicit pane target before state argument"

"$ROOT_DIR/scripts/tmux-attention" input --target "$target_pane"
"$ROOT_DIR/scripts/tmux-attention" turn-start --target "$target_pane" --project FLYWL-2533
assert_eq "" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention)" "turn-start clears its pane attention marker"
assert_eq "1" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_context_active)" "turn-start marks its pane context active"
assert_eq "1" "$(tmux_test show-window-option -t "$target_pane" -v @agent_context_active)" "turn-start derives active window summary"
assert_eq "FLYWL-2533" "$(tmux_test show-window-option -t "$target_pane" -v @agent_context_project)" "turn-start stores an explicit project"
assert_eq "FLYWL-2533" "$(tmux_test display-message -p -t "$target_pane" '#{E:@tmux_attention_context}')" "context format renders active project"

"$ROOT_DIR/scripts/tmux-attention" turn-start --target "$other_pane" --project ORC
assert_eq "1" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_context_active)" "first pane stays active when second agent starts"
assert_eq "1" "$(tmux_test show-options -pqv -t "$other_pane" @agent_pane_context_active)" "second pane tracks its own active agent"

"$ROOT_DIR/scripts/tmux-attention" review --target "$other_pane" --reason needs_review
"$ROOT_DIR/scripts/tmux-attention" input --target "$target_pane" --reason approval_required
assert_eq "review" "$(tmux_test show-options -pqv -t "$other_pane" @agent_pane_attention)" "second pane keeps its independent review state"
assert_eq "input" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention)" "first pane keeps its independent input state"
assert_eq "input" "$(tmux_test show-window-option -t "$target_pane" -v @agent_attention)" "window summary chooses highest-priority pane state"
assert_eq "approval_required" "$(tmux_test show-window-option -t "$target_pane" -v @agent_attention_reason)" "window summary carries winning pane reason"
assert_contains "input $target_pane" "$("$marker_cli" why --target "$other_pane")" "history identifies the winning sibling pane"

assert_eq "×2" "$(tmux_test display-message -p -t "$target_pane" '#{E:@tmux_attention_tab_count}')" "count includes both requests"
"$ROOT_DIR/scripts/tmux-attention" clear --target "$target_pane"
assert_eq "" "$(tmux_test display-message -p -t "$target_pane" '#{E:@tmux_attention_tab_count}')" "single request needs no count"
assert_eq "review" "$(tmux_test show-window-option -t "$target_pane" -v @agent_attention)" "clearing one pane reveals the next-highest window state"

"$ROOT_DIR/scripts/tmux-attention" turn-stop --target "$target_pane"
assert_eq "" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_context_active)" "turn-stop clears only its pane context"
assert_eq "1" "$(tmux_test show-window-option -t "$target_pane" -v @agent_context_active)" "window stays active while another pane agent works"

"$ROOT_DIR/scripts/tmux-attention" turn-stop --target "$other_pane"
assert_eq "" "$(tmux_test show-window-option -t "$target_pane" -v @agent_context_active)" "window summary clears after the final pane agent stops"
# Last-resort tier: a pane outside any repo falls back to the directory basename. Uses a
# dedicated non-git directory rather than the pane the suite happens to start in, because
# that pane sits inside this checkout, so the assertion used to depend on whether the
# developer's tree was clean and on whether its branch carried a ticket.
plain_dir="$TMP_BIN/not-a-repo"
mkdir -p "$plain_dir"
nogit_pane="$(tmux_test new-window -d -P -F '#{pane_id}' -n nogit -c "$plain_dir")"
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$nogit_pane"
assert_eq "not-a-repo" "$(tmux_test show-window-option -t "$nogit_pane" -v @agent_context_idle_project)" "idle label falls back to the directory outside a repo"
assert_eq "not-a-repo" "$(tmux_test display-message -p -t "$nogit_pane" '#{E:@tmux_attention_context}')" "context format falls back to the directory outside a repo"

# Idle tier: with no turn running, the context label should still identify the window by
# ticket when the pane sits in a repo on a ticket branch. Without this the status bar shows
# a directory name, which is the same for every worktree of the same repo.
idle_repo="$TMP_BIN/idle-repo"
mkdir -p "$idle_repo"
(
	cd "$idle_repo" &&
		git init -q . &&
		git -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init &&
		git checkout -q -b feature/FLYWL-4242-idle-label
) >/dev/null 2>&1
idle_pane="$(tmux_test new-window -d -P -F '#{pane_id}' -n idle -c "$idle_repo")"
# `new-window -n` turns automatic-rename off, which the tab label now reads as a
# deliberately chosen name. These assertions are about the derived label, so put the
# window back in the auto-named state tmux gives a window nobody has renamed. The
# deliberate-name case has its own test below.
tmux_test set-window-option -t "$idle_pane" automatic-rename on
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$idle_pane"
assert_eq "FLYWL-4242 · idle-label" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_idle_project)" "refresh derives an idle project and slug from the branch"
assert_eq "FLYWL-4242 · idle-label" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_context}')" "context format renders the idle ticket and branch slug with no active turn"
assert_eq "FLYWL-4242" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_tab_label}')" "tab label renders the idle ticket"

# An agent can publish semantic task context once and keep it across turns. This is
# intentionally separate from turn-start --project, which remains a one-turn override.
"$ROOT_DIR/scripts/tmux-attention" project set AGENT-77 --slug borrower-dashboard --target "$idle_pane"
assert_eq "AGENT-77" "$(tmux_test show-options -pqv -t "$idle_pane" @agent_pane_context_override)" "project set stores a pane-local override"
assert_eq "borrower-dashboard" "$(tmux_test show-options -pqv -t "$idle_pane" @agent_pane_context_slug)" "project set stores a separate descriptive slug"
assert_eq "AGENT-77 · borrower-dashboard" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_idle_project)" "project slug enriches the idle status label"
assert_eq "AGENT-77" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_idle_tab_project)" "idle tab project remains compact"
assert_eq "1" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_idle_specific)" "project override is meaningful smart-tab context"

"$ROOT_DIR/scripts/tmux-attention" turn-start --target "$idle_pane"
assert_eq "AGENT-77 · borrower-dashboard" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_project)" "turn-start reuses the persistent project and slug"
assert_eq "AGENT-77" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_tab_project)" "active tab project remains compact"
"$ROOT_DIR/scripts/tmux-attention" turn-done --target "$idle_pane"
assert_eq "AGENT-77" "$(tmux_test show-options -pqv -t "$idle_pane" @agent_pane_context_override)" "turn-done preserves the project override"
assert_eq "borrower-dashboard" "$(tmux_test show-options -pqv -t "$idle_pane" @agent_pane_context_slug)" "turn-done preserves the project slug"
assert_eq "AGENT-77 · borrower-dashboard" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_context}')" "completed turn keeps the detailed project visible"
assert_eq "AGENT-77" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_tab_label}')" "tab omits the descriptive slug"

"$ROOT_DIR/scripts/tmux-attention" project clear --target "$idle_pane"
assert_eq "" "$(tmux_test show-options -pqv -t "$idle_pane" @agent_pane_context_override)" "project clear removes the pane-local override"
assert_eq "" "$(tmux_test show-options -pqv -t "$idle_pane" @agent_pane_context_slug)" "project clear removes the pane-local slug"
assert_eq "FLYWL-4242 · idle-label" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_idle_project)" "project clear restores automatic ticket and slug inference"

# Worktree-local metadata is stronger than branch inference, but records its branch so
# it cannot silently survive a checkout to unrelated work. `project sync` refreshes an
# already-active pane without converting the derived value into a persistent override.
metadata_file="$(git -C "$idle_repo" rev-parse --absolute-git-dir)/tmux-attention-context"
printf 'branch=feature/FLYWL-4242-idle-label\nproject=META-42\nslug=metadata-label\n' >"$metadata_file"
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$idle_pane"
assert_eq "META-42 · metadata-label" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_context}')" "matching worktree metadata outranks branch inference"
assert_eq "META-42" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_tab_label}')" "metadata keeps the tab project compact"

"$ROOT_DIR/scripts/tmux-attention" turn-start --target "$idle_pane"
printf 'branch=feature/FLYWL-4242-idle-label\nproject=META-42\nslug=updated-label\n' >"$metadata_file"
"$ROOT_DIR/scripts/tmux-attention" project sync --target "$idle_pane"
assert_eq "META-42 · updated-label" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_context}')" "project sync refreshes active worktree metadata"
assert_eq "" "$(tmux_test show-options -pqv -t "$idle_pane" @agent_pane_context_override)" "project sync does not create a pane override"

printf 'branch=feature/OTHER-1-stale\nproject=STALE-1\nslug=wrong-branch\n' >"$metadata_file"
"$ROOT_DIR/scripts/tmux-attention" project sync --target "$idle_pane"
assert_eq "FLYWL-4242 · idle-label" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_context}')" "stale metadata is ignored after a branch mismatch"
"$ROOT_DIR/scripts/tmux-attention" turn-stop --target "$idle_pane"
rm -f "$metadata_file"
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$idle_pane"

# Activity layer: a verb rides alongside the project without replacing it, and is opt-in.
"$ROOT_DIR/scripts/tmux-attention" turn-start --target "$idle_pane" --project ACT-1
"$ROOT_DIR/scripts/tmux-attention" activity --target "$idle_pane" rebasing
assert_eq "rebasing" "$(tmux_test show-options -pqv -t "$idle_pane" @agent_pane_activity)" "activity stores a pane-local verb"
assert_eq "rebasing" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_activity)" "activity rolls into the window summary"
assert_eq "ACT-1" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_context}')" "activity is hidden while show-activity is off"

tmux_test set-option -g @tmux_attention_show_activity "on"
assert_eq "ACT-1 rebasing" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_context}')" "activity appends to the project when enabled"
assert_eq "ACT-1" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_tab_label}')" "tab label stays compact when activity is shown in status"

"$ROOT_DIR/scripts/tmux-attention" activity --target "$idle_pane" --clear
assert_eq "ACT-1" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_context}')" "activity can be cleared"

"$ROOT_DIR/scripts/tmux-attention" activity --target "$idle_pane" testing
"$ROOT_DIR/scripts/tmux-attention" turn-stop --target "$idle_pane"
assert_eq "" "$(tmux_test show-options -pqv -t "$idle_pane" @agent_pane_activity)" "turn-stop clears a stale activity"
tmux_test set-option -g @tmux_attention_show_activity "off"

# Dirty marker: a derived label flags uncommitted changes, and the marker is configurable.
printf 'change\n' >"$idle_repo/tracked.txt"
(cd "$idle_repo" && git add tracked.txt && git -c user.email=t@example.com -c user.name=t commit -q -m add) >/dev/null 2>&1
printf 'edited\n' >>"$idle_repo/tracked.txt"
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$idle_pane"
assert_eq "FLYWL-4242* · idle-label" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_idle_project)" "dirty tree appends the default marker"

tmux_test set-option -g @tmux_attention_dirty_marker "off"
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$idle_pane"
assert_eq "FLYWL-4242 · idle-label" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_idle_project)" "dirty marker can be turned off"

check_git_state() {
	"$ROOT_DIR/scripts/tmux-attention" refresh --target "$idle_pane"
	assert_eq "$1" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_git_state)" "$2"
}
check_git_state "" "separate git state defaults off"
tmux_test set-option -g @tmux_attention_git_state on
check_git_state modified "unstaged tracked change"
git -C "$idle_repo" add tracked.txt
check_git_state staged "index-only change"
printf 'more\n' >>"$idle_repo/tracked.txt"
check_git_state modified "unstaged wins over staged"
blob="$(git -C "$idle_repo" rev-parse HEAD:tracked.txt)"
printf '100644 %s 2\tconflict.txt\n100644 %s 3\tconflict.txt\n' "$blob" "$blob" | git -C "$idle_repo" update-index --index-info
check_git_state conflict "unmerged paths win over edits"
git -C "$idle_repo" update-index --force-remove -- conflict.txt
git -C "$idle_repo" restore --staged -- tracked.txt
tmux_test set-option -g @tmux_attention_git_state off
check_git_state "" "disabling separate git state clears previous values"

tmux_test set-option -g @tmux_attention_dirty_marker "~"
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$idle_pane"
assert_eq "FLYWL-4242~ · idle-label" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_idle_project)" "dirty marker is configurable"

tmux_test set-option -g @tmux_attention_dirty_marker "off"
(cd "$idle_repo" && git checkout -q -- tracked.txt) >/dev/null 2>&1
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$idle_pane"
assert_eq "FLYWL-4242 · idle-label" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_idle_project)" "clean tree drops the marker"

tmux_test set-option -g @tmux_attention_git_state on
check_git_state "" "clean tracked files have no Git badge"
tmux_test set-option -g @tmux_attention_git_state off

# Worktree hint is opt-in and off by default.
wt_path="$TMP_BIN/wt-FLYWL-4242-second"
(cd "$idle_repo" && git worktree add -q -b feature/FLYWL-4242-second "$wt_path") >/dev/null 2>&1
wt_pane="$(tmux_test new-window -d -P -F '#{pane_id}' -n wt -c "$wt_path")"
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$wt_pane"
assert_eq "FLYWL-4242 · second" "$(tmux_test show-window-option -t "$wt_pane" -v @agent_context_idle_project)" "worktree hint is off by default"

tmux_test set-option -g @tmux_attention_worktree_hint "on"
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$wt_pane"
assert_eq "FLYWL-4242@wt-FLYWL-4242-second · second" "$(tmux_test show-window-option -t "$wt_pane" -v @agent_context_idle_project)" "worktree hint disambiguates a linked worktree"

"$ROOT_DIR/scripts/tmux-attention" refresh --target "$idle_pane"
assert_eq "FLYWL-4242 · idle-label" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_idle_project)" "worktree hint is not added to the main checkout"
tmux_test set-option -g @tmux_attention_worktree_hint "off"

# An active turn still wins over the idle label.
"$ROOT_DIR/scripts/tmux-attention" turn-start --target "$idle_pane" --project OVERRIDE-1
assert_eq "OVERRIDE-1" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_context}')" "active project outranks the idle label"
assert_eq "OVERRIDE-1" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_tab_label}')" "tab label prefers the active project"
"$ROOT_DIR/scripts/tmux-attention" turn-stop --target "$idle_pane"
assert_eq "FLYWL-4242 · idle-label" "$(tmux_test display-message -p -t "$idle_pane" '#{E:@tmux_attention_context}')" "context returns to the idle ticket and slug after the turn stops"

# The refresh hook must actually be registered, or the idle label silently stays empty and
# the whole feature is inert. This is the wiring that was missing when the label was added.
# Query each event by name: a bare `show-hooks -g` omits pane-scoped events such as
# pane-focus-in, so asserting against the full dump would report a false miss.
for hook_event in after-select-window client-attached client-session-changed pane-focus-in; do
	hook_out="$(tmux_test show-hooks -g "$hook_event" 2>/dev/null || printf '')"
	assert_contains "refresh --target" "$hook_out" "refresh is wired to $hook_event"
done

# End to end: selecting a window should populate the idle label via the hook, with no
# explicit refresh call. Clear it first so a stale value cannot make this pass.
tmux_test set-window-option -t "$idle_pane" @agent_context_idle_project ""
tmux_test select-window -t "$idle_pane"
sleep 2
assert_eq "FLYWL-4242 · idle-label" "$(tmux_test show-window-option -t "$idle_pane" -v @agent_context_idle_project)" "after-select-window hook repopulates the idle label"

# A window someone named keeps that name, even where a ticket IS derivable. Overriding it
# replaced distinct tabs ("poc", "bug", "riskos") with one repeated repo name for every
# window sharing a checkout, which is strictly less information than the names it replaced.
named_pane="$(tmux_test new-window -d -P -F '#{pane_id}' -n riskos -c "$idle_repo")"
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$named_pane"
assert_eq "FLYWL-4242 · idle-label" "$(tmux_test show-window-option -t "$named_pane" -v @agent_context_idle_project)" "a deliberately named window still derives its detailed idle label"
assert_eq "riskos" "$(tmux_test display-message -p -t "$named_pane" '#{E:@tmux_attention_tab_label}')" "tab label keeps a deliberately chosen window name"
assert_eq "FLYWL-4242 · idle-label" "$(tmux_test display-message -p -t "$named_pane" '#{E:@tmux_attention_context}')" "context still shows the ticket and slug for a deliberately named window"

tmux_test set-option -g @tmux_attention_tab_mode "smart"
assert_eq "riskos · FLYWL-4242" "$(tmux_test display-message -p -t "$named_pane" '#{E:@tmux_attention_tab_label}')" "smart tab mode appends meaningful ticket context"

tmux_test set-option -g @tmux_attention_tab_mode "compact"
assert_eq "FLYWL-4242" "$(tmux_test display-message -p -t "$named_pane" '#{E:@tmux_attention_tab_label}')" "compact tab mode replaces an agent name with the ticket"

# An active explicit project is also meaningful smart context.
tmux_test set-option -g @tmux_attention_tab_mode "smart"
"$ROOT_DIR/scripts/tmux-attention" turn-start --target "$named_pane" --project TURN-9
assert_eq "riskos · TURN-9" "$(tmux_test display-message -p -t "$named_pane" '#{E:@tmux_attention_tab_label}')" "smart tab mode appends an explicit active project"
assert_eq "TURN-9" "$(tmux_test display-message -p -t "$named_pane" '#{E:@tmux_attention_context}')" "context still shows the active project for a named window"
"$ROOT_DIR/scripts/tmux-attention" turn-stop --target "$named_pane"

tmux_test set-option -g @tmux_attention_tab_mode "context"
assert_eq "FLYWL-4242" "$(tmux_test display-message -p -t "$named_pane" '#{E:@tmux_attention_tab_label}')" "context tab mode replaces a deliberate name"
tmux_test set-option -g @tmux_attention_tab_mode "preserve"
assert_eq "riskos" "$(tmux_test display-message -p -t "$named_pane" '#{E:@tmux_attention_tab_label}')" "preserve tab mode restores the deliberate name"

# Tab label falls back to the window name, not a directory, when nothing better exists.
plain_pane="$(tmux_test new-window -d -P -F '#{pane_id}' -n plainwin -c "$TMP_BIN")"
tmux_test set-window-option -t "$plain_pane" @agent_context_idle_project ""
assert_eq "plainwin" "$(tmux_test display-message -p -t "$plain_pane" '#{E:@tmux_attention_tab_label}')" "tab label falls back to the window name"
tmux_test set-option -g @tmux_attention_tab_mode "smart"
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$plain_pane"
assert_eq "plainwin" "$(tmux_test display-message -p -t "$plain_pane" '#{E:@tmux_attention_tab_label}')" "smart tab mode does not append a generic directory"
tmux_test set-option -g @tmux_attention_tab_mode "preserve"

"$ROOT_DIR/scripts/tmux-attention" clear --target "$other_pane"
"$ROOT_DIR/scripts/tmux-attention" turn-start --target "$target_pane" --project RESPONSE-READY
"$ROOT_DIR/scripts/tmux-attention" turn-done --target "$target_pane" --source codex --reason response_ready
assert_eq "" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_context_active)" "turn-done clears pane context"
assert_eq "" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_context_project)" "turn-done clears pane project"
assert_eq "done" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention)" "turn-done sets pane-local done state"
assert_eq "codex" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention_source)" "turn-done records integration source"
assert_eq "response_ready" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention_reason)" "turn-done records response-ready reason"
assert_eq "done" "$(tmux_test show-window-option -t "$target_pane" -v @agent_attention)" "turn-done derives done window summary"
assert_eq "" "$(tmux_test show-window-option -t "$target_pane" -v @agent_context_active)" "turn-done clears derived window context"
# turn-done ends the turn, so the context must drop back to the idle tier rather than keep
# showing the finished turn's project. Compared against the window's own idle label so this
# does not depend on where the suite is checked out.
assert_eq "$(tmux_test show-window-option -t "$target_pane" -v @agent_context_idle_project)" "$(tmux_test display-message -p -t "$target_pane" '#{E:@tmux_attention_context}')" "turn-done restores idle context"

"$ROOT_DIR/scripts/tmux-attention" turn-active --target "$target_pane" --project CONTINUED
assert_eq "" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention)" "turn-active clears a premature response-ready marker"
assert_eq "1" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_context_active)" "turn-active restores pane context after continued activity"
assert_eq "CONTINUED" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_context_project)" "turn-active restores the continued project"
permission_cli="$ROOT_DIR/scripts/tmux-attention"
permission_state() {
	tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention
}
assert_eq "★" "$(tmux_test show-options -gqv @tmux_attention_icon_pinned)" "portable pin default"
assert_eq "5" "$(tmux_test show-options -gqv @tmux_attention_permission_delay)" "Codex grace period defaults to five seconds"
tmux_test set-option -g @tmux_attention_permission_delay 1
"$permission_cli" permission-request --target "$target_pane" --source codex
assert_eq "" "$(permission_state)" "quick approval starts without a bolt"
"$permission_cli" permission-finished --target "$target_pane" --source codex
sleep 2
assert_eq "" "$(permission_state)" "quick approval cannot flash later"
"$permission_cli" permission-request --target "$target_pane" --source codex
assert_eq "input" "$(wait_for_window_option "$target_pane" @agent_attention input)" "waiting permission becomes visible"
"$permission_cli" turn-active --target "$target_pane" --source codex
assert_eq "" "$(permission_state)" "continuation clears the permission even without PostToolUse"
assert_eq "CONTINUED" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_context_project)" "permission preserves project"
"$permission_cli" permission-request --target "$target_pane" --source claude
assert_eq "input" "$(permission_state)" "Claude permission is immediate"
"$permission_cli" permission-finished --target "$target_pane" --source codex
assert_eq "input" "$(permission_state)" "other agent cannot clear Claude permission"
"$permission_cli" permission-finished --target "$target_pane" --source claude
assert_eq "" "$(permission_state)" "Claude completion clears its own permission"
"$permission_cli" permission-request --target "$target_pane" --source codex
"$permission_cli" review --target "$target_pane"
sleep 2
assert_eq "review" "$(permission_state)" "queued permission cannot replace review"
"$permission_cli" clear --target "$target_pane"
# Simulate an approved command still running, a late prompt, and approval
# before PostToolUse. The foreground process is a shell in this fixture.
tmux_test set-option -g @tmux_attention_codex_prompt on
prompt_pane=$(tmux_test new-window -d -P -F '#{pane_id}' -n prompt 'printf "Running tool"; read -r a; printf "\033[2J\033[H  1. Yes, proceed (y)\n"; read -r b; printf "\033[2J\033[HRunning tool"; sleep 30')
"$permission_cli" permission-request --target "$prompt_pane" --source codex
sleep 2
assert_eq "" "$(tmux_test show-options -pqv -t "$prompt_pane" @agent_pane_attention)" "running command never raises a permission"
tmux_test send-keys -t "$prompt_pane" Enter
assert_eq "input" "$(wait_for_window_option "$prompt_pane" @agent_attention input)" "late Codex approval menu raises input"
tmux_test send-keys -t "$prompt_pane" Enter
assert_eq "" "$(wait_for_window_option "$prompt_pane" @agent_attention '')" "approval clears before the tool finishes"
tmux_test kill-pane -t "$prompt_pane"
tmux_test set-option -gu @tmux_attention_codex_prompt
tmux_test set-option -g @tmux_attention_permission_delay 0
"$permission_cli" permission-request --target "$target_pane" --source codex
assert_eq "input" "$(permission_state)" "zero delay is immediate"
"$permission_cli" input --target "$target_pane" --source codex --reason manual
"$permission_cli" permission-finished --target "$target_pane" --source codex
assert_eq "input" "$(permission_state)" "manual input survives completion"
"$permission_cli" clear --target "$target_pane"
tmux_test set-option -g @tmux_attention_permission_delay 5
"$permission_cli" permission-request --target "$target_pane" --source codex
"$permission_cli" turn-done --target "$target_pane"
assert_eq "" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pending_permission)" "stop cancels a pending permission"
"$permission_cli" review --target "$target_pane"
"$permission_cli" turn-active --source codex --project CONTINUED --target "$target_pane"
assert_eq "review" "$(permission_state)" "inactive continuation preserves unrelated requests"


"$ROOT_DIR/scripts/tmux-attention" review --target "$target_pane" --reason needs_review
"$ROOT_DIR/scripts/tmux-attention" turn-active --target "$target_pane" --project IGNORED
assert_eq "review" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention)" "turn-active leaves an already-active pane untouched"
assert_eq "CONTINUED" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_context_project)" "turn-active preserves the existing project"
"$ROOT_DIR/scripts/tmux-attention" clear --target "$target_pane"
"$ROOT_DIR/scripts/tmux-attention" turn-stop --target "$target_pane"

"$ROOT_DIR/scripts/tmux-attention" turn-start --target "$target_pane"
assert_eq "" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention)" "next turn-start clears response-ready marker"
assert_eq "tmux-attention" "$(tmux_test show-window-option -t "$target_pane" -v @agent_context_project)" "turn-start derives the Git repository name"
"$ROOT_DIR/scripts/tmux-attention" turn-stop --target "$target_pane"

"$ROOT_DIR/scripts/tmux-attention" blocked --target "$target_pane" --source moshi --reason approval_required
assert_eq "blocked" "$("$ROOT_DIR/scripts/tmux-attention" get --target "$target_pane")" "CLI gets explicit target state"

target_json="$("$ROOT_DIR/scripts/tmux-attention" get --target "$target_pane" --format json)"
assert_contains '"scope":"pane"' "$target_json" "CLI JSON get reports pane scope"
assert_contains "\"target\":\"$target_pane\"" "$target_json" "CLI JSON get includes pane target"
assert_contains '"state":"blocked"' "$target_json" "CLI JSON get includes state"
assert_contains '"source":"moshi"' "$target_json" "CLI JSON get includes source metadata"
assert_contains '"reason":"approval_required"' "$target_json" "CLI JSON get includes reason metadata"
assert_contains '"updated_at":"' "$target_json" "CLI JSON get includes updated_at metadata"
assert_contains '"project_override":null' "$target_json" "CLI JSON get reports an empty project override"

"$ROOT_DIR/scripts/tmux-attention" project set JSON-88 --target "$target_pane"
project_json="$("$ROOT_DIR/scripts/tmux-attention" get --target "$target_pane" --format json)"
assert_contains '"project_override":"JSON-88"' "$project_json" "CLI JSON get includes the project override"
assert_contains '"project_slug":null' "$project_json" "CLI JSON get reports an empty project slug"
"$ROOT_DIR/scripts/tmux-attention" project set JSON-88 --slug json-context --target "$target_pane"
project_json="$("$ROOT_DIR/scripts/tmux-attention" get --target "$target_pane" --format json)"
assert_contains '"project_slug":"json-context"' "$project_json" "CLI JSON get includes the project slug"
"$ROOT_DIR/scripts/tmux-attention" project clear --target "$target_pane"

list_text="$("$ROOT_DIR/scripts/tmux-attention" list --session tmux-attention-test)"
assert_contains " blocked" "$list_text" "CLI list includes marked windows"

list_json="$("$ROOT_DIR/scripts/tmux-attention" list --session tmux-attention-test --format json)"
assert_contains '"window_name":"target"' "$list_json" "CLI JSON list includes window name"
assert_contains "\"pane_id\":\"$target_pane\"" "$list_json" "CLI JSON list includes pane identity"
assert_contains '"source":"moshi"' "$list_json" "CLI JSON list includes metadata"
"$ROOT_DIR/scripts/tmux-attention" review --target "$target_pane"
stamp="$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention_updated_at)"
list_json="$("$ROOT_DIR/scripts/tmux-attention" list --session tmux-attention-test --format json)"
assert_contains "\"source\":null,\"reason\":null,\"updated_at\":\"$stamp\"" "$list_json" "list preserves empty marker metadata"


"$ROOT_DIR/scripts/tmux-attention" event approval_required --target "$target_pane" --source moshi
assert_eq "input" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention)" "CLI event maps approval_required to pane-local input"
event_json="$("$ROOT_DIR/scripts/tmux-attention" get --target "$target_pane" --format json)"
assert_contains '"reason":"approval_required"' "$event_json" "CLI event stores default reason"

"$ROOT_DIR/scripts/tmux-attention" event session_started --target "$target_pane" --source moshi
assert_eq "" "$(tmux_test show-options -pqv -t "$target_pane" @agent_pane_attention)" "CLI event maps session_started to pane-local clear"
cleared_json="$("$ROOT_DIR/scripts/tmux-attention" get --target "$target_pane" --format json)"
assert_contains '"source":null' "$cleared_json" "CLI clear removes source metadata"
assert_contains '"reason":null' "$cleared_json" "CLI clear removes reason metadata"

missing_target_rc=0
"$ROOT_DIR/scripts/tmux-attention" --target >/dev/null 2>&1 || missing_target_rc=$?
assert_eq "2" "$missing_target_rc" "CLI rejects missing target argument"

assert_contains "window-status-format" "$("$ROOT_DIR/scripts/tmux-attention" status-format)" "CLI prints default status format"
assert_contains "@catppuccin_window_text" "$("$ROOT_DIR/scripts/tmux-attention" catppuccin-format)" "CLI prints Catppuccin status format"
assert_contains "@tmux_attention_context" "$("$ROOT_DIR/scripts/tmux-attention" context-format)" "CLI prints agent context format"

tmux_test set-option -gq window-status-format "#{E:@tmux_attention_tab_icon} #{E:@tmux_attention_tab_label}"
doctor_output="$(
	TMUX_PANE="$pane" \
	TMUX_ATTENTION_CLAUDE_SETTINGS="$TMP_BIN/doctor-claude.json" \
	TMUX_ATTENTION_CODEX_HOOKS="$TMP_BIN/doctor-codex.json" \
		"$ROOT_DIR/scripts/tmux-attention" doctor
)"
assert_contains "ok - tmux command is available" "$doctor_output" "doctor checks tmux availability"
assert_contains "ok - plugin status option is loaded" "$doctor_output" "doctor checks plugin status option"
assert_contains "ok - tmux status line includes tmux-attention" "$doctor_output" "doctor checks status-line wiring"
assert_contains "python3" "$doctor_output" "doctor reports python3 availability"
assert_contains "codex: not installed" "$doctor_output" "doctor reports hook status"

# Machine-local dispatcher hooks are valid integrations even though install-hooks does not
# own their JSON entries. Doctor should recognize the active mapping instead of telling the
# user to install a duplicate direct hook stack.
DOCTOR_CLAUDE="$TMP_BIN/dispatcher-claude/settings.json"
DOCTOR_CODEX="$TMP_BIN/dispatcher-codex/hooks.json"
mkdir -p "${DOCTOR_CLAUDE%/*}/hooks/handlers" "${DOCTOR_CODEX%.json}/handlers"
cat >"$DOCTOR_CLAUDE" <<'EOF'
{"hooks":{"UserPromptSubmit":[{"command":"dispatch.sh prompt-clear"}],"Stop":[{"command":"dispatch.sh agent-turn-stop"}]}}
EOF
cat >"$DOCTOR_CODEX" <<'EOF'
{"hooks":{"UserPromptSubmit":[{"command":"dispatch.sh prompt-clear"}],"PreToolUse":[{"command":"dispatch.sh agent-turn-active"}],"Stop":[{"command":"dispatch.sh agent-turn-stop"}]}}
EOF
for handler_dir in "${DOCTOR_CLAUDE%/*}/hooks/handlers" "${DOCTOR_CODEX%.json}/handlers"; do
	printf '#!/bin/sh\ntmux-attention turn-start\n' >"$handler_dir/prompt-clear"
	printf '#!/bin/sh\ntmux-attention turn-done\n' >"$handler_dir/agent-turn-stop"
	chmod +x "$handler_dir/prompt-clear" "$handler_dir/agent-turn-stop"
done
printf '#!/bin/sh\ntmux-attention turn-active\n' >"${DOCTOR_CODEX%.json}/handlers/agent-turn-active"
chmod +x "${DOCTOR_CODEX%.json}/handlers/agent-turn-active"

dispatcher_doctor_output="$(
	TMUX_PANE="$pane" \
	TMUX_ATTENTION_CLAUDE_SETTINGS="$DOCTOR_CLAUDE" \
	TMUX_ATTENTION_CODEX_HOOKS="$DOCTOR_CODEX" \
		"$ROOT_DIR/scripts/tmux-attention" doctor
)"
assert_contains "ok - claude hooks installed through dispatcher" "$dispatcher_doctor_output" "doctor recognizes Claude dispatcher hooks"
assert_contains "ok - codex hooks installed through dispatcher" "$dispatcher_doctor_output" "doctor recognizes Codex dispatcher hooks"

doctor_probe_output="$(
	TMUX_PANE="$pane" \
	TMUX_ATTENTION_CLAUDE_SETTINGS="$TMP_BIN/doctor-probe-claude.json" \
	TMUX_ATTENTION_CODEX_HOOKS="$TMP_BIN/doctor-probe-codex.json" \
		"$ROOT_DIR/scripts/tmux-attention" doctor --probe
)"
assert_contains "marker probe rendered a marker" "$doctor_probe_output" "doctor probe still accepts --probe"

tmux_test set-option -gq @tmux_attention_icon_input "CUSTOM"
tmux_test set-option -gq @tmux_attention_clear_delay "3"
"$ROOT_DIR/tmux-attention.tmux"

assert_eq "CUSTOM" "$(tmux_test show-option -gqv @tmux_attention_icon_input)" "plugin preserves configured icon override"
assert_eq "3" "$(tmux_test show-option -gqv @tmux_attention_clear_delay)" "plugin preserves configured delay override"

tmux_test set-window-option -t "$pane" @agent_attention ''
tmux_test set-window-option -t "$pane" @agent_context_active ''
assert_eq "" "$(tmux_test display-message -p -t "$pane" '#{E:@tmux_attention_tab_icon}')" "tab icon is empty without attention or active agent"
tmux_test set-window-option -t "$pane" @agent_context_active '1'
assert_eq "✦" "$(tmux_test display-message -p -t "$pane" '#{E:@tmux_attention_tab_icon}')" "tab icon renders working agent"
tmux_test set-window-option -t "$pane" @agent_attention blocked
assert_eq "▲" "$(tmux_test display-message -p -t "$pane" '#{E:@tmux_attention_tab_icon}')" "attention icon takes precedence over working agent"
tmux_test set-window-option -t "$pane" @agent_attention ''
tmux_test set-window-option -t "$pane" @agent_context_active ''

HOOK_TMP="$(mktemp -d "${TMPDIR:-/tmp}/tmux-attention-hooks.XXXXXX")"
CLAUDE_SETTINGS="$HOOK_TMP/claude/settings.json"
CODEX_HOOKS="$HOOK_TMP/codex/hooks.json"

TMUX_ATTENTION_CLAUDE_SETTINGS="$CLAUDE_SETTINGS" \
TMUX_ATTENTION_CODEX_HOOKS="$CODEX_HOOKS" \
	"$ROOT_DIR/scripts/install-hooks" all >/dev/null

claude_status="$(
	TMUX_ATTENTION_CLAUDE_SETTINGS="$CLAUDE_SETTINGS" \
	TMUX_ATTENTION_CODEX_HOOKS="$CODEX_HOOKS" \
		"$ROOT_DIR/scripts/install-hooks" --status claude
)"
codex_status="$(
	TMUX_ATTENTION_CLAUDE_SETTINGS="$CLAUDE_SETTINGS" \
	TMUX_ATTENTION_CODEX_HOOKS="$CODEX_HOOKS" \
		"$ROOT_DIR/scripts/install-hooks" --status codex
)"

assert_contains "claude: installed" "$claude_status" "Claude hooks install into custom settings path"
assert_contains "codex: installed" "$codex_status" "Codex hooks install into custom hooks path"

relocated_status="$(
	TMUX_ATTENTION_CLI="/some/other/location/tmux-attention" \
	TMUX_ATTENTION_CLAUDE_SETTINGS="$CLAUDE_SETTINGS" \
	TMUX_ATTENTION_CODEX_HOOKS="$CODEX_HOOKS" \
		"$ROOT_DIR/scripts/install-hooks" --status claude
)"
assert_contains "claude: installed" "$relocated_status" "hook status ignores the CLI path"

# A CLI under $HOME is emitted as a portable "$HOME"-relative command so the
# generated hook config does not embed a machine-specific absolute path.
portable_print="$(
	TMUX_ATTENTION_CLI="$HOME/.config/tmux/plugins/tmux-attention/scripts/tmux-attention" \
		"$ROOT_DIR/scripts/install-hooks" --print claude
)"
# The literal characters $HOME must survive into the command (expanded by the
# hook runner's shell, not at install time); single quotes are intentional.
# shellcheck disable=SC2016
assert_contains '$HOME' "$portable_print" "managed command references \$HOME"
assert_contains "/.config/tmux/plugins/tmux-attention/scripts/tmux-attention" \
	"$portable_print" "managed command keeps the relative CLI path"
case "$portable_print" in
	*"$HOME/.config/tmux/plugins/tmux-attention"*)
		fail "managed command embedded the literal home path"
		;;
	*)
		pass "managed command does not embed the literal home path"
		;;
esac

# A CLI outside $HOME keeps its absolute path (no false $HOME rewrite).
absolute_print="$(
	TMUX_ATTENTION_CLI="/opt/tmux-attention/tmux-attention" \
		"$ROOT_DIR/scripts/install-hooks" --print claude
)"
assert_contains "/opt/tmux-attention/tmux-attention" \
	"$absolute_print" "managed command keeps an absolute CLI path outside \$HOME"
assert_not_contains "idle_prompt" "$absolute_print" "idle prompts never become requests"
assert_contains "permission_prompt" "$absolute_print" "Claude permission matcher"
assert_contains "permission-finished --source claude" "$absolute_print" "Claude retires resolved permissions"
assert_contains "tmux-attention turn-start" "$absolute_print" "Claude hooks start agent context"
assert_not_contains "--agent" "$absolute_print" "Claude hooks do not send agent identity"
assert_contains "turn-done --source claude --reason response_ready" "$absolute_print" "Claude Stop hook marks a completed response"
assert_not_contains "turn-stop" "$absolute_print" "Claude Stop hook uses the atomic completed-turn transition"

absolute_codex_print="$(
	TMUX_ATTENTION_CLI="/opt/tmux-attention/tmux-attention" \
		"$ROOT_DIR/scripts/install-hooks" --print codex
)"
assert_contains '"PreToolUse"' "$absolute_codex_print" "Codex hooks observe resumed tool activity"
assert_contains '"matcher": ".*"' "$absolute_codex_print" "Codex activity hook matches every tool"
assert_contains "permission-request --source codex" "$absolute_codex_print" "Codex delay hook"
assert_contains "permission-finished --source codex" "$absolute_codex_print" "Codex completion hook"
assert_contains "turn-active" "$absolute_codex_print" "Codex activity hook restores working context"
assert_contains "turn-done --source codex --reason response_ready" "$absolute_codex_print" "Codex Stop hook marks a completed response"

TMUX_ATTENTION_CLAUDE_SETTINGS="$CLAUDE_SETTINGS" \
TMUX_ATTENTION_CODEX_HOOKS="$CODEX_HOOKS" \
	"$ROOT_DIR/scripts/install-hooks" all >/dev/null

hook_marker_count="$(
	python3 - "$CLAUDE_SETTINGS" "$CODEX_HOOKS" <<'PY'
import json
import sys

count = 0
for path in sys.argv[1:]:
    with open(path, "r", encoding="utf-8") as handle:
        data = json.load(handle)
    for groups in data.get("hooks", {}).values():
        for group in groups:
            for hook in group.get("hooks", []):
                if "tmux-attention:" in hook.get("command", ""):
                    count += 1
print(count)
PY
)"
assert_eq "10" "$hook_marker_count" "hook installer is idempotent"

TMUX_ATTENTION_CLAUDE_SETTINGS="$CLAUDE_SETTINGS" \
TMUX_ATTENTION_CODEX_HOOKS="$CODEX_HOOKS" \
	"$ROOT_DIR/scripts/install-hooks" --uninstall all >/dev/null

uninstalled_marker_count="$(
	python3 - "$CLAUDE_SETTINGS" "$CODEX_HOOKS" <<'PY'
import json
import sys

count = 0
for path in sys.argv[1:]:
    with open(path, "r", encoding="utf-8") as handle:
        data = json.load(handle)
    for groups in data.get("hooks", {}).values():
        for group in groups:
            for hook in group.get("hooks", []):
                if "tmux-attention:" in hook.get("command", ""):
                    count += 1
print(count)
PY
)"
assert_eq "0" "$uninstalled_marker_count" "hook uninstaller removes managed entries"
rm -rf "$HOOK_TMP"

# install-hooks argument parsing: flags may follow the target, extras are
# rejected, and uninstall never creates or rewrites files with nothing to remove.
ARGS_TMP="$(mktemp -d "${TMPDIR:-/tmp}/tmux-attention-args.XXXXXX")"
ARGS_CLAUDE="$ARGS_TMP/claude/settings.json"
ARGS_CODEX="$ARGS_TMP/codex/hooks.json"

TMUX_ATTENTION_CLAUDE_SETTINGS="$ARGS_CLAUDE" \
TMUX_ATTENTION_CODEX_HOOKS="$ARGS_CODEX" \
	"$ROOT_DIR/scripts/install-hooks" claude >/dev/null
TMUX_ATTENTION_CLAUDE_SETTINGS="$ARGS_CLAUDE" \
TMUX_ATTENTION_CODEX_HOOKS="$ARGS_CODEX" \
	"$ROOT_DIR/scripts/install-hooks" claude --uninstall >/dev/null
assert_contains "claude: not installed" "$(
	TMUX_ATTENTION_CLAUDE_SETTINGS="$ARGS_CLAUDE" \
	TMUX_ATTENTION_CODEX_HOOKS="$ARGS_CODEX" \
		"$ROOT_DIR/scripts/install-hooks" --status claude
)" "install-hooks accepts --uninstall after the target"

extra_args_rc=0
TMUX_ATTENTION_CLAUDE_SETTINGS="$ARGS_CLAUDE" \
TMUX_ATTENTION_CODEX_HOOKS="$ARGS_CODEX" \
	"$ROOT_DIR/scripts/install-hooks" claude codex >/dev/null 2>&1 || extra_args_rc=$?
assert_eq "2" "$extra_args_rc" "install-hooks rejects extra target arguments"

unknown_arg_rc=0
TMUX_ATTENTION_CLAUDE_SETTINGS="$ARGS_CLAUDE" \
TMUX_ATTENTION_CODEX_HOOKS="$ARGS_CODEX" \
	"$ROOT_DIR/scripts/install-hooks" --uninstall claude bogus >/dev/null 2>&1 || unknown_arg_rc=$?
assert_eq "2" "$unknown_arg_rc" "install-hooks rejects unknown arguments"

TMUX_ATTENTION_CLAUDE_SETTINGS="$ARGS_TMP/never/claude.json" \
TMUX_ATTENTION_CODEX_HOOKS="$ARGS_TMP/never/codex.json" \
	"$ROOT_DIR/scripts/install-hooks" --uninstall all >/dev/null
if [ ! -e "$ARGS_TMP/never/claude.json" ] && [ ! -e "$ARGS_TMP/never/codex.json" ]; then
	pass "uninstall does not create missing config files"
else
	fail "uninstall does not create missing config files"
fi

printf '{"hooks": {"Stop": []}}\n' >"$ARGS_TMP/unmanaged.json"
before_unmanaged="$(cat "$ARGS_TMP/unmanaged.json")"
TMUX_ATTENTION_CLAUDE_SETTINGS="$ARGS_TMP/unmanaged.json" \
TMUX_ATTENTION_CODEX_HOOKS="$ARGS_TMP/never/codex.json" \
	"$ROOT_DIR/scripts/install-hooks" --uninstall claude >/dev/null
assert_eq "$before_unmanaged" "$(cat "$ARGS_TMP/unmanaged.json")" "uninstall leaves configs without managed entries untouched"
unmanaged_backup_count=0
for f in "$ARGS_TMP/unmanaged.json".bak.*; do
	[ -e "$f" ] || continue
	unmanaged_backup_count=$((unmanaged_backup_count + 1))
done
assert_eq "0" "$unmanaged_backup_count" "uninstall does not back up configs without managed entries"

rm -rf "$ARGS_TMP"

SETUP_TMP="$(mktemp -d "${TMPDIR:-/tmp}/tmux-attention-setup.XXXXXX")"
SETUP_TMUX_CONF="$SETUP_TMP/.tmux.conf"
SETUP_CLAUDE_SETTINGS="$SETUP_TMP/claude/settings.json"
SETUP_CODEX_HOOKS="$SETUP_TMP/codex/hooks.json"

TMUX_ATTENTION_TMUX_CONF="$SETUP_TMUX_CONF" \
TMUX_ATTENTION_CLAUDE_SETTINGS="$SETUP_CLAUDE_SETTINGS" \
TMUX_ATTENTION_CODEX_HOOKS="$SETUP_CODEX_HOOKS" \
	"$ROOT_DIR/scripts/setup" >/dev/null

assert_contains "window-status-format" "$(cat "$SETUP_TMUX_CONF")" "setup writes default tmux status snippet"
assert_contains "codex: installed" "$(
	TMUX_ATTENTION_CLAUDE_SETTINGS="$SETUP_CLAUDE_SETTINGS" \
	TMUX_ATTENTION_CODEX_HOOKS="$SETUP_CODEX_HOOKS" \
		"$ROOT_DIR/scripts/install-hooks" --status codex
)" "setup defaults to Codex hooks"

custom_setup_output="$(
	TMUX_ATTENTION_TMUX_CONF="$SETUP_TMUX_CONF" \
	TMUX_ATTENTION_CLAUDE_SETTINGS="$SETUP_CLAUDE_SETTINGS" \
	TMUX_ATTENTION_CODEX_HOOKS="$SETUP_CODEX_HOOKS" \
		"$ROOT_DIR/scripts/setup" codex
)"
assert_contains "tmux source-file $SETUP_TMUX_CONF" "$custom_setup_output" "setup prints custom tmux reload path"

TMUX_ATTENTION_TMUX_CONF="$SETUP_TMUX_CONF" \
TMUX_ATTENTION_CLAUDE_SETTINGS="$SETUP_CLAUDE_SETTINGS" \
TMUX_ATTENTION_CODEX_HOOKS="$SETUP_CODEX_HOOKS" \
	"$ROOT_DIR/scripts/setup" codex --status-line catppuccin >/dev/null

setup_block_count="$(
	python3 - "$SETUP_TMUX_CONF" <<'PY'
import sys
from pathlib import Path

text = Path(sys.argv[1]).read_text(encoding="utf-8")
print(text.count("# tmux-attention: begin"))
PY
)"
assert_eq "1" "$setup_block_count" "setup updates one managed tmux config block"
assert_contains "@catppuccin_window_text" "$(cat "$SETUP_TMUX_CONF")" "setup can switch to Catppuccin status snippet"

TMUX_ATTENTION_TMUX_CONF="$SETUP_TMUX_CONF" \
TMUX_ATTENTION_CLAUDE_SETTINGS="$SETUP_CLAUDE_SETTINGS" \
TMUX_ATTENTION_CODEX_HOOKS="$SETUP_CODEX_HOOKS" \
	"$ROOT_DIR/scripts/setup" codex --uninstall >/dev/null

assert_contains "codex: not installed" "$(
	TMUX_ATTENTION_CLAUDE_SETTINGS="$SETUP_CLAUDE_SETTINGS" \
	TMUX_ATTENTION_CODEX_HOOKS="$SETUP_CODEX_HOOKS" \
		"$ROOT_DIR/scripts/install-hooks" --status codex
)" "setup uninstall removes selected hooks"

uninstall_block_count="$(
	python3 - "$SETUP_TMUX_CONF" <<'PY'
import sys
from pathlib import Path

text = Path(sys.argv[1]).read_text(encoding="utf-8")
print(text.count("# tmux-attention: begin"))
PY
)"
assert_eq "0" "$uninstall_block_count" "setup uninstall removes managed tmux config block"

TMUX_ATTENTION_TMUX_CONF="$SETUP_TMUX_CONF" \
TMUX_ATTENTION_CLAUDE_SETTINGS="$SETUP_CLAUDE_SETTINGS" \
TMUX_ATTENTION_CODEX_HOOKS="$SETUP_CODEX_HOOKS" \
	"$ROOT_DIR/scripts/setup" codex --reload >/dev/null

assert_contains "@tmux_attention_status" "$(tmux_test show-option -gqv window-status-format)" "setup reload sources custom tmux config"

TMUX_ATTENTION_TMUX_CONF="$SETUP_TMP/no-status.conf" \
TMUX_ATTENTION_CLAUDE_SETTINGS="$SETUP_TMP/no-status-claude.json" \
TMUX_ATTENTION_CODEX_HOOKS="$SETUP_TMP/no-status-codex.json" \
	"$ROOT_DIR/scripts/setup" codex --status-line none >/dev/null

if [ ! -e "$SETUP_TMP/no-status.conf" ]; then
	pass "setup can skip tmux status config"
else
	fail "setup can skip tmux status config"
fi

rm -rf "$SETUP_TMP"

# CLI subcommands and exit codes.
assert_contains "tmux-attention" "$("$ROOT_DIR/scripts/tmux-attention" version)" "CLI version prints a version string"
assert_contains "Usage:" "$("$ROOT_DIR/scripts/tmux-attention" --help)" "CLI help prints usage"

if TMUX_PANE="$pane" "$ROOT_DIR/scripts/tmux-attention" bogus-state >/dev/null 2>&1; then
	unknown_rc=0
else
	unknown_rc=$?
fi
assert_eq "2" "$unknown_rc" "CLI exits 2 on unknown state"

# --reason/--source metadata is stored as tab-separated fields elsewhere (see
# `list`), so a literal tab or newline in either would misalign columns.
clean_rc=0
TMUX_PANE="$pane" "$ROOT_DIR/scripts/tmux-attention" input --reason "agent needs approval" >/dev/null 2>&1 || clean_rc=$?
assert_eq "0" "$clean_rc" "CLI accepts a --reason with no control characters"

tabbed_reason="$(printf 'agent\tneeds approval')"
tab_reason_rc=0
TMUX_PANE="$pane" "$ROOT_DIR/scripts/tmux-attention" input --reason "$tabbed_reason" >/dev/null 2>&1 || tab_reason_rc=$?
assert_eq "2" "$tab_reason_rc" "CLI rejects a --reason containing a tab"

newlined_reason="$(printf 'agent\nneeds approval')"
nl_reason_rc=0
TMUX_PANE="$pane" "$ROOT_DIR/scripts/tmux-attention" input --reason "$newlined_reason" >/dev/null 2>&1 || nl_reason_rc=$?
assert_eq "2" "$nl_reason_rc" "CLI rejects a --reason containing a newline"

tabbed_source="$(printf 'a\tb')"
tab_source_rc=0
TMUX_PANE="$pane" "$ROOT_DIR/scripts/tmux-attention" input --source "$tabbed_source" >/dev/null 2>&1 || tab_source_rc=$?
assert_eq "2" "$tab_source_rc" "CLI rejects a --source containing a tab"

tabbed_project="$(printf 'FLYWL-2533\tbad')"
tab_project_rc=0
TMUX_PANE="$pane" "$ROOT_DIR/scripts/tmux-attention" turn-start --project "$tabbed_project" >/dev/null 2>&1 || tab_project_rc=$?
assert_eq "2" "$tab_project_rc" "turn-start rejects a project containing a tab"

bell_char="$(printf '\a')"
bell_output="$(env -u TMUX_PANE "$ROOT_DIR/scripts/tmux-attention" input 2>/dev/null || true)"
assert_eq "$bell_char" "$bell_output" "CLI rings the bell when run outside tmux"

# Backup pruning keeps only the five newest backups.
PRUNE_TMP="$(mktemp -d "${TMPDIR:-/tmp}/tmux-attention-prune.XXXXXX")"

PRUNE_SETTINGS="$PRUNE_TMP/settings.json"
printf '{}\n' >"$PRUNE_SETTINGS"
seed=1
while [ "$seed" -le 8 ]; do
	printf '{}\n' >"$PRUNE_SETTINGS.bak.2000010100000$seed"
	seed=$((seed + 1))
done
TMUX_ATTENTION_CLAUDE_SETTINGS="$PRUNE_SETTINGS" \
TMUX_ATTENTION_CODEX_HOOKS="$PRUNE_TMP/codex.json" \
	"$ROOT_DIR/scripts/install-hooks" claude >/dev/null
install_backup_count=0
for f in "$PRUNE_SETTINGS".bak.*; do
	[ -e "$f" ] || continue
	install_backup_count=$((install_backup_count + 1))
done
assert_eq "5" "$install_backup_count" "install-hooks prunes old backups to five"

PRUNE_CONF="$PRUNE_TMP/prune.tmux.conf"
printf '# existing\n' >"$PRUNE_CONF"
seed=1
while [ "$seed" -le 8 ]; do
	printf '# old\n' >"$PRUNE_CONF.bak.2000010100000$seed"
	seed=$((seed + 1))
done
TMUX_ATTENTION_TMUX_CONF="$PRUNE_CONF" \
TMUX_ATTENTION_CLAUDE_SETTINGS="$PRUNE_TMP/prune-claude.json" \
TMUX_ATTENTION_CODEX_HOOKS="$PRUNE_TMP/prune-codex.json" \
	"$ROOT_DIR/scripts/setup" codex >/dev/null
setup_backup_count=0
for f in "$PRUNE_CONF".bak.*; do
	[ -e "$f" ] || continue
	setup_backup_count=$((setup_backup_count + 1))
done
assert_eq "5" "$setup_backup_count" "setup prunes old tmux config backups to five"

rm -rf "$PRUNE_TMP"

# Pane ownership. The guard is a staleness check, not a security boundary: only
# a mismatch refuses, so ad-hoc panes and manual use keep working untouched.
owner_pane="$(tmux_test new-window -P -F '#{pane_id}')"

"$ROOT_DIR/scripts/tmux-attention" blocked --target "$owner_pane" --source claude
assert_eq "blocked" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_attention)" "unowned pane still accepts writes"
assert_eq "" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_attention_verified)" "a write with no owner is recorded unverified"

"$ROOT_DIR/scripts/tmux-attention" project set OLD-1 --slug inherited-task --target "$owner_pane"
"$ROOT_DIR/scripts/tmux-attention" claim --owner agent-1 --target "$owner_pane"
assert_eq "agent-1" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_owner)" "claim stamps the pane owner"
assert_eq "" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_attention)" "claim clears the marker the pane inherited"
assert_contains "(no recorded events)" "$("$marker_cli" why --target "$owner_pane")" "claim resets history"
assert_eq "" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_context_override)" "claim clears an inherited project override"
assert_eq "" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_context_slug)" "claim clears an inherited project slug"

"$ROOT_DIR/scripts/tmux-attention" blocked --target "$owner_pane" --owner agent-1 --source claude
assert_eq "blocked" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_attention)" "matching owner may write"
assert_eq "1" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_attention_verified)" "a matching write is recorded verified"

"$marker_cli" turn-start --target "$owner_pane" --owner agent-1 --project test
assert_eq "" "$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_attention_verified)" "turn start resets verification"
"$marker_cli" turn-done --target "$owner_pane" --owner agent-1
assert_eq 1 "$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_attention_verified)" "owned completion is verified"
"$marker_cli" turn-done --target "$owner_pane"
assert_eq "" "$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_attention_verified)" "anonymous completion loses verification"
"$marker_cli" blocked --target "$owner_pane" --owner agent-1
mismatch_rc=0
mismatch_err="$("$ROOT_DIR/scripts/tmux-attention" "done" --target "$owner_pane" --owner agent-2 2>&1)" || mismatch_rc=$?
assert_eq "1" "$mismatch_rc" "a mismatched owner is refused"
assert_contains "does not match pane owner" "$mismatch_err" "the refusal explains itself"
assert_eq "blocked" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_attention)" "a refused write leaves the marker untouched"

TMUX_ATTENTION_OWNER=agent-1 "$ROOT_DIR/scripts/tmux-attention" review --target "$owner_pane"
assert_eq "review" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_attention)" "TMUX_ATTENTION_OWNER works like --owner"

"$ROOT_DIR/scripts/tmux-attention" clear --target "$owner_pane"
assert_eq "" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_attention)" "a caller with no owner may still clear an owned pane"

"$ROOT_DIR/scripts/tmux-attention" project set OWNED-1 --slug owned-task --target "$owner_pane"
"$ROOT_DIR/scripts/tmux-attention" input --target "$owner_pane" --owner agent-1
"$ROOT_DIR/scripts/tmux-attention" disown --target "$owner_pane"
assert_eq "" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_owner)" "disown removes the stamp"
assert_eq "" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_attention_verified)" "verified cannot outlive the owner that granted it"
assert_eq "" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_context_override)" "disown clears the project override"
assert_eq "" "$(tmux_test show-options -pqv -t "$owner_pane" @agent_pane_context_slug)" "disown clears the project slug"

"$ROOT_DIR/scripts/tmux-attention" claim --owner agent-9 --target "$owner_pane"
"$ROOT_DIR/scripts/tmux-attention" input --target "$owner_pane" --owner agent-9
owner_json="$("$ROOT_DIR/scripts/tmux-attention" get --target "$owner_pane" --format json)"
assert_contains '"owner":"agent-9"' "$owner_json" "get json reports the pane owner"
assert_contains '"verified":true' "$owner_json" "get json reports verification"

for event in 1 2 3 4 5 6 7 8 9; do
	"$marker_cli" input --target "$owner_pane" --reason "request-$event"
done
archive="$(tmux_test show-options -p -t "$owner_pane" | grep '^@agent_day_')"
assert_contains "reason=request-1" "$archive" "Orbit retains events displaced from the CLI slots"
history="$("$marker_cli" why --target "$owner_pane")"
assert_not_contains "request-1" "$history" "history evicts older entries"
assert_contains "reason=request-9" "$(printf '%s\n' "$history" | sed -n '/ id=/{p;q;}')" "newest marker appears first"
assert_eq "8" "$(printf '%s\n' "$history" | awk '/ id=/ {n++} END {print n}')" "history is capped at eight entries"

id="$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_attention_id)"
"$marker_cli" snooze --target "$owner_pane" --marker-id "$id" --minutes 5
deadline="$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_snooze_until)"
assert_eq "0" "$(tmux_test show-option -wqv -t "$owner_pane" @agent_attention_count)" "snoozed requests are excluded from the window count"
assert_contains "\"marker_id\":\"$id\"" "$("$marker_cli" get --target "$owner_pane" --format json)" "get exposes selected generation"
[ "$deadline" -gt "$(date +%s)" ] || fail "missing snooze deadline"
assert_eq stale "$("$marker_cli" snooze --target "$owner_pane" --marker-id "$id" --minutes 60)" "second snooze reports conflict"
assert_eq "$deadline" "$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_snooze_until)" "second snooze preserves the original deadline"
assert_eq "" "$(tmux_test show-window-option -t "$owner_pane" -v @agent_attention)" "snoozed marker is hidden"
assert_eq stale "$("$marker_cli" ack --target "$owner_pane" --marker-id "$id" --expect-until 0)" "pending ack cannot erase a new snooze"
assert_eq stale "$("$marker_cli" ack --target "$owner_pane" --marker-id "$id" --expect-until "$((deadline + 1))")" "ack rejects a changed snooze deadline"
assert_eq "$deadline" "$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_snooze_until)" "stale acknowledgements preserve the deadline"
"$marker_cli" wake --target "$owner_pane" --marker-id "$id" --until "$deadline"
assert_eq stale "$("$marker_cli" ack --target "$owner_pane" --marker-id "$id" --expect-until "$deadline")" "snoozed ack cannot clear a resumed marker"
assert_eq input "$(tmux_test show-window-option -t "$owner_pane" -v @agent_attention)" "wake restores pending marker"
if FAIL_WAKE_TIMER=1 "$marker_cli" snooze --target "$owner_pane" --marker-id "$id" --minutes 15; then
	fail "snooze succeeded without a wake timer"
fi
assert_eq "" "$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_snooze_until)" "failed wake timer restores pending request"
assert_eq input "$(tmux_test show-window-option -t "$owner_pane" -v @agent_attention)" "failed wake timer preserves window alert"
"$marker_cli" snooze --target "$owner_pane" --marker-id "$id" --minutes 15
"$marker_cli" review --target "$owner_pane" --reason replacement
"$marker_cli" ack --target "$owner_pane" --marker-id "$id"
assert_eq review "$(tmux_test show-window-option -t "$owner_pane" -v @agent_attention)" "replacement breaks snooze and survives stale ack"
id="$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_attention_id)"
"$marker_cli" ack --target "$owner_pane" --marker-id "$id"
assert_eq "" "$("$marker_cli" get --target "$owner_pane")" "ack clears selected marker"
assert_contains replacement "$(tmux_test show-option -pqv -t "$owner_pane" @agent_last_clear)" "receipt records the cleared reason"
"$marker_cli" disown --target "$owner_pane"
assert_not_contains "@agent_day_" "$(tmux_test show-options -p -t "$owner_pane")" "disown drops Orbit history"
assert_eq "" "$(tmux_test show-option -pqv -t "$owner_pane" @agent_last_clear)" "recent clears do not cross owners"

"$marker_cli" claim --owner previous --target "$owner_pane"
"$marker_cli" turn-start --project OLD-1 --target "$owner_pane"
"$marker_cli" activity --target "$owner_pane" rebasing
"$marker_cli" summary set previous task --target "$owner_pane"
"$marker_cli" claim --owner current --target "$owner_pane"
context_format='#{@agent_pane_context_active}|#{@agent_pane_context_project}|#{@agent_pane_activity}|#{@agent_pane_summary}'
assert_eq '|||' "$(tmux_test display-message -pt "$owner_pane" "$context_format")" "claim drops the previous task and active turn"
"$marker_cli" turn-active --project NEW-2 --target "$owner_pane" --owner current
"$marker_cli" summary set current task --target "$owner_pane"
if TMUX_ATTENTION_OWNER=previous "$marker_cli" disown --target "$owner_pane" 2>/dev/null; then
	fail "late exit released the new owner"
fi
assert_eq current "$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_owner)" "late exit preserves the new owner"
assert_eq '1|NEW-2||current task' "$(tmux_test display-message -pt "$owner_pane" "$context_format")" "late exit preserves the new turn"
"$marker_cli" review --owner current --target "$owner_pane"
id="$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_attention_id)"
"$marker_cli" snooze --target "$owner_pane" --marker-id "$id" --minutes 5
deadline="$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_snooze_until)"
"$marker_cli" disown --owner current --target "$owner_pane"
assert_eq '|||' "$(tmux_test display-message -pt "$owner_pane" "$context_format")" "disown clears active context"
assert_eq "$deadline" "$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_snooze_until)" "disown preserves the snooze deadline"
"$marker_cli" wake --target "$owner_pane" --marker-id "$id" --until "$deadline"
assert_eq review "$(tmux_test show-window-option -t "$owner_pane" -v @agent_attention)" "original wake still works after disown"
"$marker_cli" snooze --target "$owner_pane" --marker-id "$id" --minutes 5
deadline="$(tmux_test show-option -pqv -t "$owner_pane" @agent_pane_snooze_until)"
"$marker_cli" ack --target "$owner_pane" --marker-id "$id" --expect-until "$deadline"
assert_eq "" "$("$marker_cli" get --target "$owner_pane")" "ack accepts the exact snoozed deadline"

claim_rc=0
"$ROOT_DIR/scripts/tmux-attention" claim --target "$owner_pane" >/dev/null 2>&1 || claim_rc=$?
assert_eq "2" "$claim_rc" "claim without an owner is a usage error"

# Shell integration. The emitted code is the only way ownership can be driven,
# since the owner id has to reach the agent's environment at launch.
init_fish="$("$ROOT_DIR/scripts/tmux-attention" shell-init fish claude)"
assert_contains "function tmux_attention_claim" "$init_fish" "fish init defines the claim helper"
assert_contains "function tmux_attention_disown" "$init_fish" "fish init defines the disown helper"
assert_contains "function claude --wraps=claude" "$init_fish" "fish init wraps a named command"

init_bash="$("$ROOT_DIR/scripts/tmux-attention" shell-init bash claude codex)"
assert_contains "tmux_attention_claim()" "$init_bash" "bash init defines the claim helper"
assert_contains "claude()" "$init_bash" "bash init wraps each named command"
assert_contains "codex()" "$init_bash" "bash init wraps every named command"
assert_contains "TMUX_ATTENTION_OWNER=\"\$_tao\" tmux_attention_disown" "$init_bash" "Bash wrapper releases only its own claim"

# Helpers without wrappers is the path for anyone who already wraps the command
# themselves; emitting a wrapper anyway would silently replace theirs.
init_bare="$("$ROOT_DIR/scripts/tmux-attention" shell-init bash)"
assert_contains "tmux_attention_claim()" "$init_bare" "helpers are emitted with no commands named"
assert_not_contains "claude()" "$init_bare" "no wrapper is emitted unless a command is named"

# The emitted code is generated text, so a quoting slip produces something that
# parses nowhere; check both dialects actually parse.
INIT_TMP="$(mktemp -d "${TMPDIR:-/tmp}/tmux-attention-init.XXXXXX")"
if command -v bash >/dev/null 2>&1; then
	printf '%s\n' "$init_bash" >"$INIT_TMP/init.bash"
	init_rc=0
	bash -n "$INIT_TMP/init.bash" || init_rc=$?
	assert_eq "0" "$init_rc" "emitted bash is syntactically valid"
fi
if command -v fish >/dev/null 2>&1; then
	printf '%s\n' "$init_fish" >"$INIT_TMP/init.fish"
	init_rc=0
	fish -n "$INIT_TMP/init.fish" || init_rc=$?
	assert_eq "0" "$init_rc" "emitted fish is syntactically valid"
fi
rm -rf "$INIT_TMP"

# Symlinking the CLI onto PATH is a normal install, and dirname "$0" then points
# at the link rather than the plugin -- which silently made `version` report
# unknown and shell-init emit the symlink's path.
LINK_TMP="$(mktemp -d "${TMPDIR:-/tmp}/tmux-attention-link.XXXXXX")"
ln -s "$ROOT_DIR/scripts/tmux-attention" "$LINK_TMP/tmux-attention"
ln -s "$LINK_TMP/tmux-attention" "$LINK_TMP/second-hop"
assert_eq "$("$ROOT_DIR/scripts/tmux-attention" version)" "$("$LINK_TMP/tmux-attention" version)" \
	"version resolves through a symlink"
assert_eq "$("$ROOT_DIR/scripts/tmux-attention" version)" "$("$LINK_TMP/second-hop" version)" \
	"version resolves through a chain of symlinks"
assert_contains "$ROOT_DIR/scripts/tmux-attention" "$("$LINK_TMP/tmux-attention" shell-init fish)" \
	"shell-init emits the real script path, not the symlink"
symlink_doctor_output="$(
	TMUX_PANE="$pane" \
	TMUX_ATTENTION_CLAUDE_SETTINGS="$TMP_BIN/symlink-doctor-claude.json" \
	TMUX_ATTENTION_CODEX_HOOKS="$TMP_BIN/symlink-doctor-codex.json" \
		"$LINK_TMP/tmux-attention" doctor
)"
assert_not_contains "install-hooks helper is missing" "$symlink_doctor_output" \
	"doctor resolves its helper directory through a symlink"
rm -rf "$LINK_TMP"

shell_rc=0
"$ROOT_DIR/scripts/tmux-attention" shell-init tcsh >/dev/null 2>&1 || shell_rc=$?
assert_eq "2" "$shell_rc" "an unsupported shell is a usage error"

shell_rc=0
"$ROOT_DIR/scripts/tmux-attention" shell-init >/dev/null 2>&1 || shell_rc=$?
assert_eq "2" "$shell_rc" "shell-init requires a shell name"

# tmux 3.8 features: both are opt-in, so a plain load must leave behavior as-is.
assert_eq "off" "$(tmux_test show-option -gqv @tmux_attention_working_animation)" \
	"working animation is off by default"
assert_eq "off" "$(tmux_test show-option -gqv @tmux_attention_shell_done)" "shell done is off by default"
assert_contains "@tmux_attention_working_spinner" "$(tmux_test show-option -gqv @tmux_attention_tab_icon)" \
	"tab icon can switch to the working spinner"

tmux_version="$(tmux_test display-message -p '#{version}')"
tmux_version="${tmux_version#next-}"
tmux_major="${tmux_version%%.*}"
tmux_minor="${tmux_version#*.}"
tmux_minor="${tmux_minor%%[!0-9]*}"
if [ "$tmux_major" -gt 3 ] || { [ "$tmux_major" -eq 3 ] && [ "$tmux_minor" -ge 8 ]; }; then
	tmux_test set-option -gq @tmux_attention_working_frame_ticks 2
	tmux_test set-option -gq @tmux_attention_working_frames "a,b"
	"$ROOT_DIR/tmux-attention.tmux"
	assert_eq "#{A/2:a,b}" "$(tmux_test show-option -gqv @tmux_attention_working_spinner)" \
		"working spinner follows the configured frames and ticks on reload"
	tmux_test set-option -gq @tmux_attention_working_style robot
	"$ROOT_DIR/tmux-attention.tmux"
	assert_eq "#{A/2:✧,✦,✶,✦}" "$(tmux_test show-option -gqv @tmux_attention_working_spinner)" "robot falls back to Unicode without Orbit"
	tmux_test set-option -g @tmux_attention_icon_set orbit
	"$ROOT_DIR/tmux-attention.tmux"
	assert_contains "#{A/2:󵅐,󵅑," "$(tmux_test show-option -gqv @tmux_attention_working_spinner)" "robot uses Visor with Orbit"
	tmux_test set-option -g @tmux_attention_icon_set unicode
	tmux_test set-option -gq @tmux_attention_working_style spinner
	"$ROOT_DIR/tmux-attention.tmux"
	assert_eq "#{A/2:a,b}" "$(tmux_test show-option -gqv @tmux_attention_working_spinner)" \
		"switching back to the spinner style restores the configured frames"
	tmux_test set-option -gq @tmux_attention_input_on_ticks 2
	tmux_test set-option -gq @tmux_attention_input_off_ticks 1
	"$ROOT_DIR/tmux-attention.tmux"
	input_blink="$(tmux_test show-option -gqv @tmux_attention_input_blink)"
	input_icon="$(tmux_test show-option -gqv @tmux_attention_icon_input)"
	assert_eq "#{A/1:${input_icon},${input_icon}, }" "$input_blink" \
		"input blink shows the input icon, then a same-width space"
	assert_contains "@tmux_attention_input_blink" "$(tmux_test show-option -gqv @tmux_attention_tab_icon)" \
		"tab icon can blink the input state"
	assert_eq "off" "$(tmux_test show-option -gqv @tmux_attention_input_animation)" "input blink is off by default"
	assert_contains "pane_command_duration" "$(tmux_test show-hooks -g pane-command-finished)" \
		"shell done hook is installed on tmux 3.8"

	if command -v fish >/dev/null 2>&1; then
		tmux_test set-option -gq @tmux_attention_shell_done on
		tmux_test set-option -gq @tmux_attention_shell_done_min_seconds 1
		shell_pane="$(tmux_test new-window -d -P -F '#{pane_id}' -t tmux-attention-test fish --no-config)"

		# wait_for_pane_option polls a pane option until it equals the expected
		# value or about five seconds pass, then prints what it last saw.
		wait_for_pane_option() {
			_tries=0
			_seen=""
			while [ "$_tries" -lt 50 ]; do
				_seen="$(tmux_test show-options -pqv -t "$1" "$2")"
				[ "$_seen" = "$3" ] && break
				_tries=$((_tries + 1))
				sleep 0.1
			done
			printf '%s' "$_seen"
		}

		# Give fish time to print its first prompt (and OSC 133 marks).
		sleep 1.5
		tmux_test send-keys -t "$shell_pane" 'true' Enter
		sleep 1
		assert_eq "" "$(tmux_test show-options -pqv -t "$shell_pane" @agent_pane_attention)" \
			"a short shell command leaves no marker"

		tmux_test send-keys -t "$shell_pane" 'sleep 1.2; false' Enter
		assert_eq "blocked" "$(wait_for_pane_option "$shell_pane" @agent_pane_attention blocked)" \
			"a long failing shell command marks the pane blocked"
		assert_eq "command_failed" "$(tmux_test show-options -pqv -t "$shell_pane" @agent_pane_attention_reason)" \
			"a failing shell command records its reason"

		tmux_test send-keys -t "$shell_pane" 'true' Enter
		assert_eq "" "$(wait_for_pane_option "$shell_pane" @agent_pane_attention "")" "next short command clears the previous shell failure"
		assert_eq "" "$(wait_for_window_option "$shell_pane" @agent_attention "")" "shell acknowledgement clears the tab warning"

		"$marker_cli" blocked --target "$shell_pane" --source codex --reason command_failed
		tmux_test send-keys -t "$shell_pane" 'sleep 1.2; true' Enter
		sleep 2.5
		assert_eq "blocked" "$(tmux_test show-option -pqv -t "$shell_pane" @agent_pane_attention)" "starting and finishing commands preserve agent blocks"
		"$ROOT_DIR/scripts/tmux-attention" clear --target "$shell_pane"
		tmux_test send-keys -t "$shell_pane" 'sleep 1.2; true' Enter
		assert_eq "done" "$(wait_for_pane_option "$shell_pane" @agent_pane_attention "done")" \
			"a long successful shell command marks the pane done"

		"$ROOT_DIR/scripts/tmux-attention" clear --target "$shell_pane"
		tmux_test set-option -pq -t "$shell_pane" @agent_pane_owner some-agent
		tmux_test send-keys -t "$shell_pane" 'sleep 1.2; true' Enter
		sleep 2.5
		assert_eq "" "$(tmux_test show-options -pqv -t "$shell_pane" @agent_pane_attention)" \
			"agent-owned panes are left to their agent hooks"

		# Command summary: the running command shows with its elapsed time, a
		# failure keeps the name with a cross, and agent panes show nothing.
		tmux_test set-option -pq -t "$shell_pane" @agent_pane_owner ''
		tmux_test set-option -gq @tmux_attention_command_summary on
		tmux_test send-keys -t "$shell_pane" 'sleep 3' Enter
		assert_eq "sleep 3" "$(wait_for_pane_option "$shell_pane" @agent_pane_command "sleep 3")" \
			"command summary captures the full foreground command line"
		assert_contains "⏵ sleep 3" "$(tmux_test display-message -p -t "$shell_pane" '#{E:@tmux_attention_command_text}')" \
			"command text shows the running command"
		sleep 3
		tmux_test send-keys -t "$shell_pane" 'sh -c "sleep 1; exit 3"' Enter
		sleep 3
		assert_contains "✗ sh -c sleep 1; exit 3" \
			"$(tmux_test display-message -p -t "$shell_pane" '#{E:@tmux_attention_command_text}')" \
			"a failed command keeps its name with a cross"
		tmux_test set-option -pq -t "$shell_pane" @agent_pane_owner some-agent
		assert_eq "" "$(tmux_test display-message -p -t "$shell_pane" '#{E:@tmux_attention_command_text}')" \
			"agent panes never show a command summary"
		tmux_test set-option -gq @tmux_attention_command_summary off

		tmux_test kill-pane -t "$shell_pane"
		tmux_test set-option -gq @tmux_attention_shell_done off
	else
		pass "fish not installed; skipping OSC 133 shell done checks"
	fi
else
	assert_eq "#{@tmux_attention_icon_working}" "$(tmux_test show-option -gqv @tmux_attention_working_spinner)" \
		"working spinner falls back to the static icon before tmux 3.8"
fi

# Agent summary phrase: declared per pane, joined from words, trimmed, and
# carried into the window summary for the details format.
"$ROOT_DIR/scripts/tmux-attention" summary set fix PR status cache --target "$pane"
assert_eq "fix PR status cache" "$(tmux_test show-options -pqv -t "$pane" @agent_pane_summary)" \
	"summary set joins its words into one phrase"
assert_eq "fix PR status cache" "$(tmux_test show-options -wqv -t "$pane" @agent_context_summary)" \
	"the window summary carries the pane phrase"
tmux_test set-option -pq -t "$pane" @agent_pane_owner some-agent
assert_eq " · fix PR status cache" "$(tmux_test display-message -p -t "$pane" '#{E:@tmux_attention_context_details}')" \
	"an agent pane shows its summary phrase in the details slot"
tmux_test set-option -pq -t "$pane" @agent_pane_owner ''
assert_eq "" "$(tmux_test display-message -p -t "$pane" '#{E:@tmux_attention_context_details}')" \
	"a shell pane does not show the agent phrase"
tmux_test set-option -gq @tmux_attention_summary_max 10
"$ROOT_DIR/scripts/tmux-attention" summary set a much longer phrase than fits --target "$pane"
assert_eq "a much lo…" "$(tmux_test show-options -pqv -t "$pane" @agent_pane_summary)" \
	"summary phrases are trimmed to @tmux_attention_summary_max"
tmux_test set-option -gq @tmux_attention_summary_max 40
"$ROOT_DIR/scripts/tmux-attention" summary clear --target "$pane"
assert_eq "" "$(tmux_test show-options -wqv -t "$pane" @agent_context_summary)" "summary clear removes the phrase"
summary_rc=0
"$ROOT_DIR/scripts/tmux-attention" summary set --target "$pane" >/dev/null 2>&1 || summary_rc=$?
assert_eq "2" "$summary_rc" "summary set without a phrase is a usage error"

# PR status: a gh shim stands in for GitHub. The first refresh starts a
# background lookup; once it lands, the window shows the rendered PR text.
PR_TMP="$(mktemp -d "${TMPDIR:-/tmp}/tmux-attention-pr.XXXXXX")"
git -C "$PR_TMP" init -q -b feature/FLYWL-42-pr-status
git -C "$PR_TMP" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init
cat >"$TMP_BIN/gh" <<'GHEOF'
#!/bin/sh
case "$PR_SHIM_MODE" in
	none) echo 'no pull requests found for branch "x"' >&2; exit 1 ;;
	*) printf '42\tOPEN\tfalse\tAPPROVED\tpass\n' ;;
esac
GHEOF
chmod +x "$TMP_BIN/gh"
pr_pane="$(tmux_test new-window -d -P -F '#{pane_id}' -c "$PR_TMP" -t tmux-attention-test)"
tmux_test set-option -gq @tmux_attention_pr_status on
export XDG_CACHE_HOME="$PR_TMP/cache"

"$ROOT_DIR/scripts/tmux-attention" refresh --target "$pr_pane"
assert_eq "#42 ✓ approved" "$(wait_for_window_option "$pr_pane" @agent_context_pr "#42 ✓ approved")" \
	"PR status renders number, checks and review once the lookup lands"
assert_eq " · #42 ✓ approved" "$(tmux_test display-message -p -t "$pr_pane" '#{E:@tmux_attention_context_details}')" \
	"an idle shell pane falls back to the PR status"
tmux_test set-option -pq -t "$pr_pane" @agent_pane_owner some-agent
assert_eq " · #42 ✓ approved" "$(tmux_test display-message -p -t "$pr_pane" '#{E:@tmux_attention_context_details}')" \
	"an agent pane without a phrase falls back to the PR status"
"$ROOT_DIR/scripts/tmux-attention" summary set reviewing the PR --target "$pr_pane"
assert_eq " · reviewing the PR" "$(tmux_test display-message -p -t "$pr_pane" '#{E:@tmux_attention_context_details}')" \
	"an agent phrase outranks the PR status"
tmux_test set-option -pq -t "$pr_pane" @agent_pane_owner ''

rm -rf "$XDG_CACHE_HOME"
PR_SHIM_MODE=none "$ROOT_DIR/scripts/tmux-attention" refresh --target "$pr_pane"
sleep 1
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$pr_pane"
assert_eq "" "$(tmux_test show-options -wqv -t "$pr_pane" @agent_context_pr)" "a branch with no PR shows nothing"

git -C "$PR_TMP" checkout -q -b develop
rm -rf "$XDG_CACHE_HOME"
"$ROOT_DIR/scripts/tmux-attention" refresh --target "$pr_pane"
sleep 1
assert_eq "" "$(tmux_test show-options -wqv -t "$pr_pane" @agent_context_pr)" "default branches skip the PR lookup"
tmux_test kill-window -t "$pr_pane"
tmux_test set-option -gq @tmux_attention_pr_status off
unset XDG_CACHE_HOME
rm -rf "$PR_TMP" "$TMP_BIN/gh"

# A sandboxed agent cannot open the tmux socket; tmux then fails every call
# with a permission error. Simulate that with a tmux that always refuses.
BLOCKED_BIN="$TMP_BIN/blocked"
mkdir -p "$BLOCKED_BIN"
cat >"$BLOCKED_BIN/tmux" <<'EOF'
#!/bin/sh
printf 'error connecting to /tmp/tmux-test/default (Operation not permitted)\n' >&2
exit 1
EOF
chmod +x "$BLOCKED_BIN/tmux"
blocked_err="$(PATH="$BLOCKED_BIN:$PATH" TMUX="/tmp/tmux-test/default,1,0" \
	"$ROOT_DIR/scripts/tmux-attention" summary set sandbox probe --target %1 2>&1 >/dev/null || true)"
assert_contains "invalid target: %1" "$blocked_err" "blocked socket still reports the invalid target"
assert_contains "allow /tmp/tmux-test/default" "$blocked_err" "blocked socket names the socket to allow"
blocked_doctor="$(PATH="$BLOCKED_BIN:$PATH" TMUX="/tmp/tmux-test/default,1,0" \
	"$ROOT_DIR/scripts/tmux-attention" doctor 2>&1 || true)"
assert_contains "tmux server socket is not permitted" "$blocked_doctor" "doctor flags a blocked tmux socket"
reachable_doctor="$("$ROOT_DIR/scripts/tmux-attention" doctor 2>&1 || true)"
assert_contains "ok - tmux server is reachable" "$reachable_doctor" "doctor confirms a reachable tmux server"
missing_err="$("$ROOT_DIR/scripts/tmux-attention" summary set typo probe --target %999 2>&1 >/dev/null || true)"
assert_not_contains "sandbox" "$missing_err" "a plain bad target gets no sandbox hint"
rm -rf "$BLOCKED_BIN"

printf 'all checks passed\n'
