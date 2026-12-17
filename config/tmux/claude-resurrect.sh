#!/usr/bin/env bash
# tmux-resurrect post-save-layout hook: make every pane running Claude Code
# restore as `claude --resume <session-id>` instead of a bare shell.
#
# A pane's Claude is the claude process its shell started. Which conversation
# that process holds comes from claude-pane-track.sh (a Claude SessionStart
# hook), falling back to Claude's own ~/.claude/sessions/<pid>.json, whose
# sessionId goes stale after /clear or /resume.
#
# tmux.conf:
#   set -g @resurrect-hook-post-save-layout '~/.config/tmux/claude-resurrect.sh'
#   set -g @resurrect-processes '"~claude --resume "'
set -uo pipefail # no -e: a failure here must never break the save

save_file="$1"
claude_dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
state="${XDG_STATE_HOME:-$HOME/.local/state}/claude-tmux"
map="$(mktemp)" || exit 0
trap 'rm -f "$map" "$save_file.tmp"' EXIT

started() { TZ=UTC LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null; }

# Conversation held by Claude process $1.
session_of() {
  local pid="$1" sid="" when=""
  if [ -r "$state/$pid" ]; then
    IFS=$'\t' read -r sid when < "$state/$pid"
    [ "$when" = "$(started "$pid")" ] || sid="" # pid reused since it was written
  fi
  if [ -z "$sid" ]; then # Claude started before the SessionStart hook existed
    # jq exits non-zero on files with trailing junk but still prints the object
    sid="$(jq -r '.sessionId // empty' "$claude_dir/sessions/$pid.json" 2>/dev/null | head -n 1)"
  fi
  printf '%s' "$sid"
}

procs="$(ps -axo pid=,ppid=,comm=)"

tmux list-panes -a -F $'#{pane_pid}\t#{session_name}\t#{window_index}\t#{pane_index}' |
while IFS=$'\t' read -r pane_pid s w p; do
  # The pane's own process, or one its shell started, that is Claude
  # (ps shows `claude`; tmux shows the version number).
  pid="$(awk -v pp="$pane_pid" '($1 == pp || $2 == pp) &&
           ($3 ~ /(^|\/)claude$/ || $3 ~ /^[0-9]+\.[0-9]+\.[0-9]+$/) { print $1; exit }' <<< "$procs")"
  [ -n "$pid" ] || continue
  sid="$(session_of "$pid")"
  [ -n "$sid" ] || continue
  # Skip conversations with nothing saved yet (e.g. still in the picker)
  compgen -G "$claude_dir/projects/*/$sid.jsonl" > /dev/null || continue
  printf '%s\t%s\t%s\t%s\n' "$s" "$w" "$p" "$sid"
done > "$map"

# Forget Claude processes that have exited.
for f in "$state"/*; do
  [ -e "$f" ] || continue
  case "${f##*/}" in *[!0-9]*) continue ;; esac
  kill -0 "${f##*/}" 2>/dev/null || rm -f "$f"
done

# Rewrite field 11 (":<full command>") of the matching pane lines. A
# conversation open in two panes is resumed in the first only: two processes
# writing one transcript can lose messages.
awk -F'\t' -v OFS='\t' '
  FILENAME == ARGV[1] { sid[$1 SUBSEP $2 SUBSEP $3] = $4; next }
  $1 == "pane" && (($2 SUBSEP $3 SUBSEP $6) in sid) {
    id = sid[$2 SUBSEP $3 SUBSEP $6]
    if (!(id in used)) { used[id] = 1; $11 = ":claude --resume " id }
  }
  { print }
' "$map" "$save_file" > "$save_file.tmp" && mv "$save_file.tmp" "$save_file"
