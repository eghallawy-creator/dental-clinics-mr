#!/usr/bin/env bash
# Operator backup for explicitly approved file/object-store export paths.
# Never backs up PostgreSQL's live data directory and never prunes remote snapshots.
set -euo pipefail
umask 077

: "${RESTIC_REPOSITORY:?Set RESTIC_REPOSITORY}"
: "${RESTIC_PASSWORD_FILE:?Set RESTIC_PASSWORD_FILE}"
: "${RESTIC_SOURCE_PATHS_FILE:?Set RESTIC_SOURCE_PATHS_FILE}"
command -v restic >/dev/null || { printf '%s\n' 'restic binary is not installed.' >&2; exit 3; }
command -v realpath >/dev/null || { printf '%s\n' 'realpath is required.' >&2; exit 3; }

[[ -f "$RESTIC_PASSWORD_FILE" && -r "$RESTIC_PASSWORD_FILE" ]] || {
  printf '%s\n' 'RESTIC_PASSWORD_FILE must be a readable regular file.' >&2
  exit 2
}
password_mode="$(stat -c '%a' "$RESTIC_PASSWORD_FILE")"
if (( (8#$password_mode & 077) != 0 )); then
  printf '%s\n' 'RESTIC_PASSWORD_FILE must not be group/world accessible (chmod 600).' >&2
  exit 2
fi
[[ -f "$RESTIC_SOURCE_PATHS_FILE" && -r "$RESTIC_SOURCE_PATHS_FILE" ]] || {
  printf '%s\n' 'RESTIC_SOURCE_PATHS_FILE must be a readable regular file.' >&2
  exit 2
}

paths=()
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line#"${line%%[![:space:]]*}"}"
  [[ -z "$line" || "$line" == \\#* ]] && continue
  line="${line%"${line##*[![:space:]]}"}"
  [[ "$line" == /* && "$line" != "/" ]] || {
    printf 'Refusing non-absolute or root backup path: %s\n' "$line" >&2
    exit 2
  }
  resolved="$(realpath -e -- "$line")" || {
    printf 'Backup source does not exist: %s\n' "$line" >&2
    exit 2
  }
  case "$resolved" in
    /var/lib/postgresql|/var/lib/postgresql/*|/var/lib/docker|/var/lib/docker/*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*|/run|/run/*)
      printf 'Refusing protected system/database path: %s\n' "$resolved" >&2
      exit 2
      ;;
  esac
  paths+=("$resolved")
done < "$RESTIC_SOURCE_PATHS_FILE"

(( ${#paths[@]} > 0 )) || {
  printf '%s\n' 'No backup source paths were configured.' >&2
  exit 2
}

export RESTIC_PASSWORD_FILE
# Keep the normal AWS credential chain available (environment, profile or instance role).
: "${AWS_DEFAULT_REGION:=us-east-1}"
export AWS_DEFAULT_REGION

restic --repo "$RESTIC_REPOSITORY" --password-file "$RESTIC_PASSWORD_FILE" \
  backup --quiet --host "$(hostname -f 2>/dev/null || hostname)" \
  --tag dental-clinic-files "${paths[@]}"

# A bounded read-data subset catches repository damage without a full daily scrub.
read_subset="${RESTIC_READ_DATA_SUBSET:-5%}"
restic --repo "$RESTIC_REPOSITORY" --password-file "$RESTIC_PASSWORD_FILE" \
  check --read-data-subset="$read_subset"

printf 'PASS: Restic backup and %s repository data check completed.\n' "$read_subset"
