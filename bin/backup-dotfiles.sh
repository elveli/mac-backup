#!/bin/bash
# backup-dotfiles.sh - sync ~/.* (filtered), VS Code user settings and VirtualBox config to gdrive-crypt:.
# Filter rules: ~/.config/rclone/dotfiles-filter.txt
# Writes the VS Code extension list to ~/.vscode/extensions.txt first (synced with the dotfiles).
#
# Usage:
#   backup-dotfiles.sh                       run backup
#   backup-dotfiles.sh --dry-run -P          show what would change
#   backup-dotfiles.sh --delete-excluded     also remove newly excluded files from remote
#   backup-dotfiles.sh --help                this help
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
  FILTER="$HOME/.config/rclone/dotfiles-filter.txt"
  T="~"

  log() { echo "[$(date '+%Y-%m-%d %H:%M:%S %Z')] $*" | tee -a "$LOG"; }
  START=$(date +%s)
  log "START backup-dotfiles (archive: $STAMP) $*"

  [[ -f "$FILTER" ]] || { log "ERROR filter file missing: $FILTER"; exit 1; }

  # --- VS Code extension list -> ~/.vscode/extensions.txt (only rewritten when it changes) ---
  CODE=$(command -v code || echo "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code")
  if [[ -x "$CODE" && -d "$HOME/.vscode" ]]; then
    EXT="$HOME/.vscode/extensions.txt"
    if "$CODE" --list-extensions > "$EXT.tmp" 2>/dev/null && [[ -s "$EXT.tmp" ]]; then
      if cmp -s "$EXT.tmp" "$EXT"; then rm -f "$EXT.tmp"; else mv "$EXT.tmp" "$EXT"; fi
      log "VS Code extensions: $(wc -l < "$EXT" | tr -d ' ') listed in ${EXT/#$HOME/$T}"
    else
      rm -f "$EXT.tmp"
      log "SKIP VS Code extension list (code --list-extensions failed)"
    fi
  else
    log "SKIP VS Code extension list (code CLI not found)"
  fi

  # --- Dotfiles in ~ ---
  log "sync dotfiles"
  "$RCLONE" sync "$HOME" "gdrive-crypt:current/dotfiles" \
    --backup-dir "gdrive-crypt:archive/$STAMP/dotfiles" \
    --filter-from "$FILTER" \
    --skip-links \
    --fast-list --transfers 8 \
    --log-file "$LOG" --log-level INFO \
    "$@"

  # --- VS Code user settings (not caches/workspaceStorage) ---
  VSC="$HOME/Library/Application Support/Code/User"
  if [[ -d "$VSC" ]]; then
    log "sync VS Code settings"
    "$RCLONE" sync "$VSC" "gdrive-crypt:current/VSCode/User" \
      --backup-dir "gdrive-crypt:archive/$STAMP/VSCode/User" \
      --include '/settings.json' --include '/keybindings.json' \
      --include '/tasks.json' --include '/mcp.json' --include '/snippets/**' \
      --log-file "$LOG" --log-level INFO \
      "$@"
  else
    log "SKIP ~/Library/Application Support/Code/User (not found)"
  fi

  # --- VirtualBox global config ---
  if [[ -d "$HOME/Library/VirtualBox" ]]; then
    log "sync VirtualBox config"
    "$RCLONE" sync "$HOME/Library/VirtualBox" "gdrive-crypt:current/VirtualBox/Library" \
      --backup-dir "gdrive-crypt:archive/$STAMP/VirtualBox/Library" \
      --exclude '*.log*' \
      --log-file "$LOG" --log-level INFO \
      "$@"
  else
    log "SKIP ~/Library/VirtualBox (not found)"
  fi

  # --- VirtualBox VM definitions only (no disks, snapshots, logs) ---
  if [[ -d "$HOME/VirtualBox VMs" ]]; then
    log "sync VirtualBox VM definitions"
    "$RCLONE" sync "$HOME/VirtualBox VMs" "gdrive-crypt:current/VirtualBox/VMs" \
      --backup-dir "gdrive-crypt:archive/$STAMP/VirtualBox/VMs" \
      --include '*.vbox' --include '*.vbox-prev' \
      --log-file "$LOG" --log-level INFO \
      "$@"
  else
    log "SKIP ~/VirtualBox VMs (not found)"
  fi

  log "END backup-dotfiles ($(( $(date +%s) - START ))s)"
}

main "$@"; exit
