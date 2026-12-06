#!/bin/bash
# backup-gdrive.sh - sync main folders to encrypted Google Drive (gdrive-crypt:).
# Changed/deleted files are kept in gdrive-crypt:archive/YYYY-MM-DD_HHMM/.
#
# Usage:
#   backup-gdrive.sh               run backup
#   backup-gdrive.sh --dry-run -P  show what would change, with progress
#   backup-gdrive.sh --help        this help
#   (extra flags are passed to rclone)
set -euo pipefail

# Whole body in main(): bash parses it fully before running, so editing or
# git-pulling this file during a run can't make bash execute shifted bytes.
main() {
  for a in "$@"; do
    case "$a" in -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "$0"; exit 0 ;; esac
  done

  RCLONE=$(command -v rclone || echo /usr/local/bin/rclone)
  STAMP=$(date +%F_%H%M)
  LOG="$HOME/Library/Logs/rclone-backup.log"
  DIRS=(Documents Documents_local Downloads .ssh .aws)

  log() { echo "[$(date '+%Y-%m-%d %H:%M:%S %Z')] $*" | tee -a "$LOG"; }
  START=$(date +%s)
  log "START backup-gdrive (archive: $STAMP) $*"

  # Refresh ~/Documents/repo-sources/ before backing up
  if [[ -x "$HOME/bin/list-repo-sources.sh" ]]; then
    "$HOME/bin/list-repo-sources.sh" >/dev/null && log "repo list refreshed"
  fi

  for d in "${DIRS[@]}"; do
    if [[ ! -d "$HOME/$d" ]]; then
      log "SKIP $d (not found)"
      continue
    fi
    log "sync $d"
    "$RCLONE" sync "$HOME/$d" "gdrive-crypt:current/$d" \
      --backup-dir "gdrive-crypt:archive/$STAMP/$d" \
      --exclude '.DS_Store' \
      --exclude 'sso/cache/**' \
      --exclude 'cli/cache/**' \
      --fast-list --transfers 8 \
      --log-file "$LOG" --log-level INFO \
      "$@"
  done

  log "END backup-gdrive ($(( $(date +%s) - START ))s)"
}

main "$@"; exit
