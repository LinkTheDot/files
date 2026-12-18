# cargo-autoclean: when free disk space drops below a threshold, delete cargo
# build output under the given roots, least recently built first, until enough
# space is free again. Packaged by cargo-autoclean.nix, which puts GNU coreutils,
# findutils, gawk, grep and flock on PATH.
#
# It deletes one profile directory at a time (target/debug, target/ci,
# target/release, target/<triple>/debug, ...), so an idle profile goes even
# while another profile of the same target is in use.
#
# A profile directory is skipped only while cargo is compiling into it, which is
# exactly when cargo holds its .cargo-lock. Nothing else protects it: not how
# recently it was built, not rust-analyzer having proc macros loaded from it,
# not a program or test running from it. macOS keeps a deleted file working for
# a process that has it open, so those keep running; a test that starts a built
# binary partway through its run can fail, and passes again after a rebuild.

min_free_gib=100
target_free_gib=150
dry_run=false
roots=()

state_dir="${XDG_CACHE_HOME:-$HOME/Library/Caches}/cargo-autoclean"
trash_dir="$state_dir/trash"

# flock's exit status when the lock is held, distinct from the command failing.
lock_held=75

usage() {
  cat <<EOF
Usage: cargo-autoclean [OPTIONS] ROOT...

Deletes cargo profile directories (target/debug, target/release, ...) under
each ROOT, least recently built first, once free space on the first ROOT's
volume drops below --min-free-gib. Skips any that cargo is compiling into.

Options:
  --min-free-gib N      start cleaning below N GiB free (default $min_free_gib)
  --target-free-gib N   stop cleaning at N GiB free (default $target_free_gib)
  --dry-run             report what would be deleted; delete nothing
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --min-free-gib) min_free_gib="$2"; shift ;;
    --target-free-gib) target_free_gib="$2"; shift ;;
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

# The profile directories of a target: each holds the .cargo-lock that cargo
# takes while compiling into it. target/debug sits at depth 1 and
# target/<triple>/debug at depth 2; the build output inside them is pruned.
find_profiles() {
  find "$1" -mindepth 2 -maxdepth 3 \
    \( -type d \( -name deps -o -name build -o -name incremental -o -name .fingerprint \) -prune \) -o \
    \( -name .cargo-lock -printf '%h\n' \) 2>/dev/null || true
}

# Newest mtime of the directories near the top of a profile. Compiling anything
# creates entries in deps/, incremental/<crate>/ or .fingerprint/<unit>/, which
# bumps those directories' mtimes. Used only to delete the stalest first.
last_built_epoch() {
  { find "$1" -maxdepth 2 -type d -printf '%T@\n' 2>/dev/null || true; } |
    sort -n | tail -n 1 | cut -d . -f 1
}

age() {
  local minutes=$(((now - $1) / 60))
  if [ "$minutes" -lt 120 ]; then
    printf '%dm' "$minutes"
  else
    printf '%dh' $((minutes / 60))
  fi
}

# Exits with $lock_held while cargo is compiling into the profile.
check_not_building() {
  flock -n -E "$lock_held" "$1/.cargo-lock" true
}

# Renames the profile into the trash while holding its .cargo-lock, so no build
# can start halfway through, then deletes it after letting go of the lock.
# Exits with $lock_held, deleting nothing, while cargo is compiling into it.
delete_profile() {
  local profile="$1" dest
  dest="$trash_dir/$(date +%s)-$$${profile//\//_}"
  if [ "$(stat -c %d "$profile")" = "$(stat -c %d "$trash_dir")" ]; then
    flock -n -E "$lock_held" "$profile/.cargo-lock" mv -T "$profile" "$dest" || return
    rm -rf "$dest"
  else
    flock -n -E "$lock_held" "$profile/.cargo-lock" rm -rf "$profile"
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
      find_profiles "$target" | while IFS= read -r profile; do
        printf '%s\t%s\n' "$(last_built_epoch "$profile")" "$profile"
      done
    fi
  done | sort -n
)"

# In a dry run nothing is deleted, so count the would-be-freed space by hand.
simulated_freed=0
while IFS=$'\t' read -r -u 3 built profile; do
  if [ -z "$profile" ] || [ -z "$built" ]; then
    continue
  fi
  if [ $((free + simulated_freed)) -ge "$target_free_kib" ]; then
    break
  fi

  size=$(du -sk "$profile" | cut -f 1)
  status=0
  if $dry_run; then
    check_not_building "$profile" || status=$?
  else
    delete_profile "$profile" || status=$?
  fi
  if [ "$status" -eq "$lock_held" ]; then
    log "skip $profile: being built"
    continue
  elif [ "$status" -ne 0 ]; then
    log "skip $profile: could not delete it (exit $status)"
    continue
  fi

  if $dry_run; then
    log "would delete $profile ($(human "$size"), last built $(age "$built") ago)"
    simulated_freed=$((simulated_freed + size))
  else
    free=$(free_kib)
    log "deleted $profile ($(human "$size"), last built $(age "$built") ago); $(human "$free") free"
  fi
done 3<<<"$candidates"

if $dry_run; then
  log "done: would leave $(human $((free + simulated_freed))) free"
elif [ "$free" -lt "$target_free_kib" ]; then
  log "done: $(human "$free") free; everything left is being built"
else
  log "done: $(human "$free") free"
fi
