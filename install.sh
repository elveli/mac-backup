#!/bin/bash
# install.sh - symlink scripts and config from this repo into place.
#
# Usage:
#   install.sh             link scripts and filter
#   install.sh --launchd   also copy + (re)load the nightly launchd job
#   install.sh --help      this help
#
#   ~/bin/*.sh                                -> repo bin/
#   ~/.config/rclone/dotfiles-filter.txt      -> repo config/rclone/
#   ~/Library/LaunchAgents/...plist           -> copied (launchd dislikes symlinks)
# Existing non-symlink files are moved to <file>.bak-<timestamp>.
set -euo pipefail

LAUNCHD=0
for a in "$@"; do
  case "$a" in
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "$0"; exit 0 ;;
    --launchd) LAUNCHD=1 ;;
    *) echo "Unknown option: $a (see --help)" >&2; exit 2 ;;
  esac
done

REPO="$(cd "$(dirname "$0")" && pwd)"
STAMP="$(date +%Y%m%d-%H%M%S)"

link() {
  local src="$1" dst="$2"
  mkdir -p "$(dirname "$dst")"
  if [[ -e "$dst" && ! -L "$dst" ]]; then
    mv "$dst" "$dst.bak-$STAMP"; echo "backup:  $dst.bak-$STAMP"
  fi
  ln -sfn "$src" "$dst"; echo "linked:  $dst -> $src"
}

for f in "$REPO"/bin/*.sh; do link "$f" "$HOME/bin/$(basename "$f")"; done
link "$REPO/config/rclone/dotfiles-filter.txt" "$HOME/.config/rclone/dotfiles-filter.txt"

if [[ $LAUNCHD -eq 1 ]]; then
  PL="$HOME/Library/LaunchAgents/local.mac-backup.rclone-backup.plist"
  launchctl unload "$PL" 2>/dev/null || true
  cp "$REPO/launchd/local.mac-backup.rclone-backup.plist" "$PL"
  launchctl load "$PL" && echo "launchd: nightly backup at 02:00 loaded"
else
  echo "(run with --launchd to install the nightly schedule)"
fi
