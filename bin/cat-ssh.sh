#!/bin/bash
# cat-ssh.sh - dump ~/.ssh to stdout, or restore it from such a dump.
#
# Usage:
#   cat-ssh.sh                          print everything (incl. private keys)
#   cat-ssh.sh --no-private             only public keys, config, known_hosts
#   cat-ssh.sh | less                   scroll through the output
#   cat-ssh.sh --no-private | pbcopy    copy to clipboard without private keys
#   cat-ssh.sh > ssh-dump.txt           save a full dump for a new laptop
#   cat-ssh.sh --save                   save to ./ssh-dump-YYYYMMDD-HHMMSS.txt (mode 600)
#
# Restore on a new laptop:
#   cat-ssh.sh --restore ssh-dump.txt --dry-run   show what would be created
#   cat-ssh.sh --restore ssh-dump.txt             create files (orig. perms)
#   cat-ssh.sh --restore ssh-dump.txt --force     overwrite existing files
#   pbpaste | cat-ssh.sh --restore                restore from clipboard
#
# Each file's header shows its permissions (e.g. -rw------- 600); restore
# re-applies them and sets ~/.ssh to 700. Existing ~/.ssh is copied to
# ~/.ssh.bak-<timestamp> before restoring.
#
# WARNING: plain cat-ssh.sh prints private keys in clear text, and they stay
# in your terminal scrollback. Use --no-private whenever you share or paste
# the output. Delete dump files after use:  rm -P ssh-dump.txt
set -euo pipefail

NOW="$(date '+%Y-%m-%d %H:%M:%S %Z')"          # shown in output header
FILE_STAMP="$(date +%Y%m%d-%H%M%S)"            # used in saved file names
SAVE=0

DIR="$HOME/.ssh"
MODE=dump
SKIP_PRIVATE=0
FORCE=0
DRY=0
INPUT="-"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-private) SKIP_PRIVATE=1 ;;
    --restore)    MODE=restore
                  if [[ $# -gt 1 && "$2" != --* ]]; then INPUT="$2"; shift; fi ;;
    --force)      FORCE=1 ;;
    --dry-run)    DRY=1 ;;
    --save)       SAVE=1 ;;
    -h|--help)    sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "$0"; exit 0 ;;
    -*)           echo "Unknown option: $1  (see $(basename "$0") --help)" >&2; exit 2 ;;
    *)            DIR="$1" ;;
  esac
  shift
done

T="~"   # literal tilde for display (works in bash 3.2 and 5)

# Portable (macOS + Linux) permission helpers
if [[ $SAVE -eq 1 && "${MODE:-dump}" != restore ]]; then
  OUT="$PWD/ssh-dump-$FILE_STAMP.txt"
  [[ "${CSV:-0}" -eq 1 ]] && OUT="${OUT%.txt}.csv"
  umask 077; exec > "$OUT"; echo "Saved: $OUT" >&2
fi

if [[ "$(uname)" == Darwin ]]; then
  perm_sym() { stat -f '%Sp' "$1"; }; perm_oct() { stat -f '%Lp' "$1"; }
else
  perm_sym() { stat -c '%A' "$1"; };  perm_oct() { stat -c '%a' "$1"; }
fi

status() {
  local f="$1"
  if [[ $SKIP_PRIVATE -eq 1 ]] && grep -q 'PRIVATE KEY' "$f" 2>/dev/null; then
    echo "skip-private"
  elif [[ -s "$f" ]] && ! grep -Iq . "$f" 2>/dev/null; then
    echo "skip-binary"
  else
    echo "show"
  fi
}

# ---------------------------------------------------------------- dump
dump() {
  local FILES=() f mark note rel
  [[ -d "$DIR" ]] || { echo "Not a directory: $DIR" >&2; exit 1; }
  while IFS= read -r f; do FILES+=("$f"); done < <(find "$DIR" -type f | sort)

  [[ ${#FILES[@]} -gt 0 ]] || { echo "No files in $DIR" >&2; exit 0; }

  echo "# Generated: $NOW on $(hostname -s)"
  echo "===== Files in ${DIR/#$HOME/$T} (${#FILES[@]}) ====="
  for f in "${FILES[@]}"; do
    note=""
    case "$(status "$f")" in
      show)         mark="  " ;;
      skip-private) mark="- "; note=" (private key, skipped)" ;;
      skip-binary)  mark="- "; note=" (binary, skipped)" ;;
    esac
    printf '%s%s  %s%s\n' "$mark" "$(perm_sym "$f")" "${f/#$HOME/$T}" "$note"
  done
  echo

  for f in "${FILES[@]}"; do
    [[ "$(status "$f")" == "show" ]] || continue
    rel="${f/#$HOME/$T}"
    printf '===== BEGIN [%s %s] =====\n%s\n' "$(perm_sym "$f")" "$(perm_oct "$f")" "$rel"
    cat "$f"
    # make sure END marker starts on its own line
    [[ -s "$f" && "$(tail -c1 "$f" | od -An -c | tr -d ' ')" != '\n' ]] && echo
    printf '===== END %s =====\n\n' "$rel"
  done
}

# ---------------------------------------------------------------- restore
restore() {
  local line path mode target cur="" tmp="" created=0 skipped=0
  local re_begin='^===== BEGIN \[[^ ]+ ([0-7]{3,4})\] =====$'
  local want_path=0
  local re_end='^===== END (~/[^ ]+) =====$'

  if [[ $DRY -eq 0 ]]; then
    if [[ -d "$HOME/.ssh" && -n "$(ls -A "$HOME/.ssh" 2>/dev/null)" ]]; then
      local bak="$HOME/.ssh.bak-$FILE_STAMP"
      cp -Rp "$HOME/.ssh" "$bak"
      echo "Backed up existing ~/.ssh -> ${bak/#$HOME/$T}"
    fi
    mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
  fi

  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ -z "$cur" && $want_path -eq 0 && "$line" =~ $re_begin ]]; then
      mode="${BASH_REMATCH[1]}"; want_path=1; continue
    fi
    if [[ $want_path -eq 1 ]]; then
      want_path=0; path="$line"
      # safety: only allow paths inside ~/.ssh, no ..
      # shellcheck disable=SC2088  # literal ~ in dump paths, not expansion
      if [[ "$path" != "~/.ssh/"* || "$path" == *..* ]]; then
        echo "REFUSE: $path (outside ~/.ssh)" >&2; cur="__skip__"; continue
      fi
      target="$HOME/${path#\~/}"
      if [[ -e "$target" && $FORCE -eq 0 ]]; then
        echo "exists, skip (use --force): $path"; skipped=$((skipped+1))
        cur="__skip__"; continue
      fi
      cur="$target"
      if [[ $DRY -eq 1 ]]; then
        echo "would create: $path (mode $mode)"
      else
        mkdir -p "$(dirname "$target")"; chmod 700 "$(dirname "$target")"
        tmp="$(mktemp "$(dirname "$target")/.restore.XXXXXX")"
      fi
      continue
    fi

    if [[ -n "$cur" && "$line" =~ $re_end ]]; then
      if [[ "$cur" != "__skip__" && $DRY -eq 0 ]]; then
        chmod "$mode" "$tmp"; mv -f "$tmp" "$cur"
        echo "created: ${cur/#$HOME/$T} (mode $mode)"; created=$((created+1))
      fi
      cur=""; tmp=""
      continue
    fi

    if [[ -n "$cur" && "$cur" != "__skip__" && $DRY -eq 0 ]]; then
      printf '%s\n' "$line" >> "$tmp"
    fi
  done < <(if [[ "$INPUT" == "-" ]]; then cat; else cat "$INPUT"; fi)

  [[ -n "$tmp" && -f "$tmp" ]] && rm -f "$tmp" && echo "WARN: truncated dump, last file not written" >&2
  [[ $DRY -eq 0 ]] && echo "Done: $created created, $skipped skipped."
}

if [[ "$MODE" == "restore" ]]; then restore; else dump; fi
