#!/bin/sh
# Claude Code SessionStart hook: record which conversation this Claude process
# holds, so claude-resurrect.sh can resume it after a reboot. Runs on startup,
# resume (the picker or /resume), clear, compact and fork. Registered in
# config/claude/settings.json.
#
# Records are keyed by Claude's process id, not by tmux pane: a nested
# `claude -p` registers itself in the same pane and would otherwise overwrite
# the record of the Claude you're talking to.
#
# Prints nothing: SessionStart stdout is added to Claude's context.
[ -n "${TMUX_PANE:-}" ] || exit 0 # only Claude running inside tmux
sid=$(jq -r '.session_id // empty' 2>/dev/null) || exit 0
[ -n "$sid" ] || exit 0

# The Claude process running this hook: the nearest ancestor Claude Code has
# registered as ~/.claude/sessions/<pid>.json.
sessions="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/sessions"
pid=$PPID
hops=0
while [ ! -e "$sessions/$pid.json" ]; do
  hops=$((hops + 1))
  [ "$hops" -le 5 ] || exit 0
  pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
  [ -n "$pid" ] && [ "$pid" -gt 1 ] || exit 0
done

# Start time guards against the pid being reused after a reboot.
started=$(TZ=UTC LC_ALL=C ps -o lstart= -p "$pid" 2>/dev/null) || exit 0
dir="${XDG_STATE_HOME:-$HOME/.local/state}/claude-tmux"
mkdir -p "$dir" || exit 0
printf '%s\t%s\n' "$sid" "$started" > "$dir/$pid.$$" && mv "$dir/$pid.$$" "$dir/$pid"
exit 0
