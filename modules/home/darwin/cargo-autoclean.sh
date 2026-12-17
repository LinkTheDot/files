# cargo-autoclean: when free disk space drops below a threshold, delete the least
# recently built cargo target directories under the given roots until enough
# space is free again. Packaged by cargo-autoclean.nix, which puts GNU coreutils,
# findutils, gawk, grep, git and flock on PATH.
#
# A target directory is skipped while it is in use:
#   - some process has a file in it open or mapped: a cargo build holds its lock
#     file, a running server or test binary maps its executable, rust-analyzer
#     maps proc-macro dylibs;
#   - a build tool (cargo, rustc, just, ...) runs with its working directory in
#     the target's workspace, or at the root of its checkout.
# It is also skipped while fresh: compiled into within --min-idle-minutes.

min_free_gib=100
target_free_gib=150
min_idle_minutes=120
dry_run=false
roots=()

state_dir="${XDG_CACHE_HOME:-$HOME/Library/Caches}/cargo-autoclean"
trash_dir="$state_dir/trash"

usage() {
  cat <<EOF
Usage: cargo-autoclean [OPTIONS] ROOT...

Deletes idle cargo target directories under each ROOT, oldest build first,
once free space on the first ROOT's volume drops below --min-free-gib.

Options:
  --min-free-gib N      start cleaning below N GiB free (default $min_free_gib)
  --target-free-gib N   stop cleaning at N GiB free (default $target_free_gib)
  --min-idle-minutes N  never delete a target compiled into within N minutes
                        (default $min_idle_minutes)
  --dry-run             report what would be deleted; delete nothing
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --min-free-gib) min_free_gib="$2"; shift ;;
    --target-free-gib) target_free_gib="$2"; shift ;;
    --min-idle-minutes) min_idle_minutes="$2"; shift ;;
    --dry-run) dry_run=true ;;
    -h | --help) usage; exit 0 ;;
    -*) printf 'unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    *) roots+=("$(realpath "$1")") ;;
  esac
  shift
done
if [ ${#roots[@]} -eq 0 ]; then
  usage >&2
  exit 2
fi

log() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

human() {
  numfmt --to=iec-i --suffix=B --from-unit=1024 "$1"
}

free_kib() {
  df -Pk "${roots[0]}" | awk 'NR == 2 { print $4 }'
}

# Cargo writes a CACHEDIR.TAG into every target directory it creates, so this
# rules out source directories that merely happen to be named target.
find_targets() {
  find "${roots[@]}" \
    \( -type d \( -name node_modules -o -name .git -o -name .venv -o -name .direnv \) -prune \) -o \
    \( -type d \( -name target -o -name 'target-*' \) -prune -print \) 2>/dev/null || true
}

is_cargo_target() {
  grep -qs 'created by cargo' "$1/CACHEDIR.TAG"
}

# Newest mtime of the directories near the top of a target. Compiling anything
# creates entries in deps/, incremental/<crate>/ or .fingerprint/<unit>/, which
# bumps those directories' mtimes.
last_built_epoch() {
  { find "$1" -maxdepth 3 -type d -printf '%T@\n' 2>/dev/null || true; } |
    sort -n | tail -n 1 | cut -d . -f 1
}

# One lsof pass over every process, as tab-separated lines:
#   open  PID  COMMAND  PATH   a file the process has open or mapped
#   cwd   PID  COMMAND  PATH   the working directory of a build tool
snapshot_processes() {
  /usr/sbin/lsof -n -P -w -F pcfn 2>/dev/null | awk '
    /^p/ { pid = substr($0, 2); cmd = ""; next }
    /^c/ { cmd = substr($0, 2); next }
    /^f/ { fd = substr($0, 2); next }
    /^n/ {
      path = substr($0, 2)
      if (fd != "cwd") {
        print "open\t" pid "\t" cmd "\t" path
      } else if (cmd ~ /^(cargo.*|rustc|rustdoc|clippy-driver|just|bacon)$/) {
        print "cwd\t" pid "\t" cmd "\t" path
      }
    }' || true
}

# Prints why TARGET is in use and succeeds, or fails if nothing is using it.
# Takes a fresh snapshot each call, so the check runs right before a delete.
in_use_reason() {
  local target="$1" workspace checkout snapshot
  workspace="$(dirname "$target")"
  checkout="$(git -C "$workspace" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$workspace")"
  snapshot="$(snapshot_processes)"

  # Fail closed: an empty snapshot means lsof failed, not that nothing runs.
  if [ -z "$snapshot" ]; then
    printf 'could not list processes'
    return 0
  fi

  awk -F '\t' -v target="$target" -v workspace="$workspace" -v checkout="$checkout" '
    function under(path, dir) { return path == dir || index(path, dir "/") == 1 }
    $1 == "open" && under($4, target) {
      printf "%s (pid %s) has %s open", $3, $2, $4; found = 1; exit
    }
    $1 == "cwd" && (under($4, workspace) || $4 == checkout) {
      printf "%s (pid %s) is running in %s", $3, $2, $4; found = 1; exit
    }
    END { exit !found }
  ' <<<"$snapshot"
}

# Renames the target into the trash before deleting it. The rename is atomic, so
# a build that starts mid-delete gets a fresh target directory instead of a
# half-deleted one.
delete_target() {
  local target="$1" dest
  dest="$trash_dir/$(date +%s)-$$-$(basename "$(dirname "$target")")-$(basename "$target")"
  if [ "$(stat -c %d "$target")" = "$(stat -c %d "$trash_dir")" ]; then
    mv -T "$target" "$dest"
    rm -rf "$dest"
  else
    rm -rf "$target"
  fi
}

mkdir -p "$trash_dir"
exec 9>"$state_dir/lock"
if ! flock -n 9; then
  log "another run holds $state_dir/lock; exiting"
  exit 0
fi

# Left behind if an earlier run was killed mid-delete.
find "$trash_dir" -mindepth 1 -maxdepth 1 -exec rm -rf {} +

min_free_kib=$((min_free_gib * 1048576))
target_free_kib=$((target_free_gib * 1048576))
free=$(free_kib)
if [ "$free" -ge "$min_free_kib" ]; then
  if $dry_run; then
    log "$(human "$free") free, at least $min_free_gib GiB; nothing to do"
  fi
  exit 0
fi
log "$(human "$free") free, under $min_free_gib GiB; cleaning until $target_free_gib GiB free"

now=$(date +%s)
candidates="$(
  find_targets | while IFS= read -r target; do
    if is_cargo_target "$target"; then
      printf '%s\t%s\n' "$(last_built_epoch "$target")" "$target"
    fi
  done | sort -n
)"

# In a dry run nothing is deleted, so count the would-be-freed space by hand.
simulated_freed=0
while IFS=$'\t' read -r -u 3 built target; do
  if [ -z "$target" ] || [ -z "$built" ]; then
    continue
  fi
  if [ $((free + simulated_freed)) -ge "$target_free_kib" ]; then
    break
  fi

  idle_minutes=$(((now - built) / 60))
  if [ "$idle_minutes" -lt "$min_idle_minutes" ]; then
    log "skip $target: compiled into ${idle_minutes}m ago"
    continue
  fi
  if reason="$(in_use_reason "$target")"; then
    log "skip $target: $reason"
    continue
  fi

  size=$(du -sk "$target" | cut -f 1)
  if $dry_run; then
    log "would delete $target ($(human "$size"), idle $((idle_minutes / 60))h)"
    simulated_freed=$((simulated_freed + size))
    continue
  fi
  delete_target "$target"
  free=$(free_kib)
  log "deleted $target ($(human "$size"), idle $((idle_minutes / 60))h); $(human "$free") free"
done 3<<<"$candidates"

if $dry_run; then
  log "done: would leave $(human $((free + simulated_freed))) free"
elif [ "$free" -lt "$target_free_kib" ]; then
  log "done: $(human "$free") free; every other target is in use or fresh"
else
  log "done: $(human "$free") free"
fi
