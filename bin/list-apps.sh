#!/bin/bash
# list-apps.sh - list installed apps and tools on macOS.
#
# Usage:
#   list-apps.sh               apps (/Applications, ~/Applications) + brew + App Store
#   list-apps.sh --system      also include Apple system apps (/System/Applications)
#   list-apps.sh --csv         apps only, as CSV (name,version,source,path)
#   list-apps.sh > apps.txt    save the report
#   list-apps.sh --save                 save to ./apps-YYYYMMDD-HHMMSS.txt (mode 600)
#
# Source column:
#   app-store  installed from the Mac App Store
#   brew       installed as a Homebrew cask
#   apple      Apple system app (--system only)
#   other      downloaded .dmg/.pkg or installed some other way
set -euo pipefail

NOW="$(date '+%Y-%m-%d %H:%M:%S %Z')"          # shown in output header
FILE_STAMP="$(date +%Y%m%d-%H%M%S)"            # used in saved file names
SAVE=0

SYSTEM=0
CSV=0
for a in "$@"; do
  case "$a" in
    --system) SYSTEM=1 ;;
    --csv)    CSV=1 ;;
    --save)       SAVE=1 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "$0"; exit 0 ;;
    *) echo "Unknown option: $a  (see $(basename "$0") --help)" >&2; exit 2 ;;
  esac
done

if [[ $SAVE -eq 1 && "${MODE:-dump}" != restore ]]; then
  OUT="$PWD/apps-$FILE_STAMP.txt"
  [[ "${CSV:-0}" -eq 1 ]] && OUT="${OUT%.txt}.csv"
  umask 077; exec > "$OUT"; echo "Saved: $OUT" >&2
fi

[[ "$(uname)" == Darwin ]] || { echo "This script is for macOS." >&2; exit 1; }

T="~"   # literal tilde for display (bash 3.2 + 5)
HAVE_BREW=0; command -v brew >/dev/null 2>&1 && HAVE_BREW=1
HAVE_MAS=0;  command -v mas  >/dev/null 2>&1 && HAVE_MAS=1

# App bundle names installed by Homebrew casks (one per line, e.g. "Visual Studio Code.app")
CASK_APPS=""
if [[ $HAVE_BREW -eq 1 ]]; then
  CASKROOM="$(brew --prefix)/Caskroom"
  if [[ -d "$CASKROOM" ]]; then
    CASK_APPS="$(find "$CASKROOM" -maxdepth 3 -path '*/.metadata/*' -prune -o -name '*.app' -print 2>/dev/null \
                 | sed 's|.*/||' | sort -u || true)"
    # Casks move the .app to /Applications; their names are recorded in the cask json
    if command -v jq >/dev/null 2>&1; then
      CASK_APPS="$CASK_APPS
$(brew info --cask --installed --json=v2 2>/dev/null \
   | jq -r '.casks[].artifacts[]? | objects | .app? // empty | .[] | strings' 2>/dev/null \
   | sed 's|.*/||' || true)"
    fi
  fi
fi

app_version() {
  local p="$1/Contents/Info.plist" v=""
  [[ -f "$p" ]] || { echo "-"; return; }
  v="$(plutil -extract CFBundleShortVersionString raw -o - "$p" 2>/dev/null || true)"
  [[ -z "$v" ]] && v="$(plutil -extract CFBundleVersion raw -o - "$p" 2>/dev/null || true)"
  echo "${v:--}"
}

app_source() {
  local app="$1" name
  name="$(basename "$app")"
  if [[ "$app" == /System/* ]]; then echo apple
  elif [[ -d "$app/Contents/_MASReceipt" ]]; then echo app-store
  elif [[ -n "$CASK_APPS" ]] && grep -Fxq "$name" <<<"$CASK_APPS"; then echo brew
  else echo other
  fi
}

list_app_paths() {
  local dirs=(/Applications "$HOME/Applications")
  [[ $SYSTEM -eq 1 ]] && dirs+=(/System/Applications)
  local d
  for d in "${dirs[@]}"; do
    [[ -d "$d" ]] || continue
    # top level + one subfolder level (e.g. /Applications/Utilities, Adobe folders)
    find "$d" -maxdepth 2 -name '*.app' -prune 2>/dev/null
  done | sort -f
}

# ---------------------------------------------------------------- apps
APPS=()
while IFS= read -r a; do APPS+=("$a"); done < <(list_app_paths)

if [[ $CSV -eq 1 ]]; then
  echo "name,version,source,path,generated"
  for a in ${APPS[@]+"${APPS[@]}"}; do
    printf '"%s","%s","%s","%s","%s"\n' "$(basename "$a" .app)" "$(app_version "$a")" "$(app_source "$a")" "${a/#$HOME/$T}" "$NOW"
  done
  exit 0
fi

echo "# Generated: $NOW on $(hostname -s)"
echo "===== Applications (${#APPS[@]}) ====="
printf '%-40s %-16s %-10s %s\n' "NAME" "VERSION" "SOURCE" "PATH"
for a in ${APPS[@]+"${APPS[@]}"}; do
  printf '%-40.40s %-16.16s %-10s %s\n' "$(basename "$a" .app)" "$(app_version "$a")" "$(app_source "$a")" "$(dirname "${a/#$HOME/$T}")"
done
echo

# ---------------------------------------------------------------- brew
if [[ $HAVE_BREW -eq 1 ]]; then
  echo "===== Homebrew casks ($(brew list --cask -1 2>/dev/null | wc -l | tr -d ' ')) ====="
  brew list --cask --versions 2>/dev/null || true
  echo
  echo "===== Homebrew formulae you installed (brew leaves: $(brew leaves 2>/dev/null | wc -l | tr -d ' ')) ====="
  brew leaves 2>/dev/null | while IFS= read -r f; do
    brew list --versions "$f" 2>/dev/null || echo "$f"
  done
  echo
  echo "(all formulae incl. dependencies: $(brew list --formula -1 2>/dev/null | wc -l | tr -d ' ') - see: brew list --formula --versions)"
  echo
else
  echo "===== Homebrew: not installed ====="; echo
fi

# ---------------------------------------------------------------- App Store
if [[ $HAVE_MAS -eq 1 ]]; then
  echo "===== Mac App Store (mas list) ====="
  mas list 2>/dev/null || true
else
  echo "===== Mac App Store ====="
  echo "(install 'mas' for IDs: brew install mas)  Apps with source=app-store above:"
  for a in ${APPS[@]+"${APPS[@]}"}; do
    [[ -d "$a/Contents/_MASReceipt" ]] && echo "  $(basename "$a" .app)"
  done
fi
echo

echo "Tip: brew bundle dump --file=~/.homebrew/Brewfile --force   (included in dotfiles backup)"
