#!/bin/bash
# cat-bash.sh - dump your bash config files to stdout, or restore them from such a dump.
#
# Files included (if they exist):
#   ~/.bash_profile ~/.bashrc ~/.bash_login ~/.bash_logout ~/.profile ~/.inputrc
#   ~/.bash_aliases ~/.bash_functions ~/.bash/** ~/.bashrc.d/**
#   ~/.oh-my-bash/custom/** (your own files; plugin git clones skipped)
# ~/.aliases (shared with zsh) is in cat-zsh.sh.
# Never included: ~/.bash_history, ~/.bash_sessions
#
# Usage:
#   cat-bash.sh                          print everything
#   cat-bash.sh --no-secrets             mask values of TOKEN/SECRET/PASSWORD/KEY vars
#   cat-bash.sh | less                   scroll through the output
#   cat-bash.sh --no-secrets | pbcopy    copy to clipboard with secrets masked
#   cat-bash.sh > bash-dump.txt           save a full dump for a new laptop
#   cat-bash.sh --save                   save to ./bash-dump-YYYYMMDD-HHMMSS.txt (mode 600)
#
# Restore on a new laptop:
#   cat-bash.sh --restore bash-dump.txt --dry-run   show what would be created
#   cat-bash.sh --restore bash-dump.txt             create files (orig. perms)
#   cat-bash.sh --restore bash-dump.txt --force     overwrite existing files
#                                                 (old file kept as <file>.bak-<timestamp>)
#   pbpaste | cat-bash.sh --restore                restore from clipboard
#
# A dump made with --no-secrets has masked values and should not be restored.
# Install oh-my-bash / plugins on the new laptop before restoring (if you use them).
# Then open a new terminal (or: exec bash -l).
#
# WARNING: plain cat-bash.sh prints any tokens/passwords exported in your bash
# files in clear text. Use --no-secrets whenever you share or paste the output.
set -euo pipefail

NOW="$(date '+%Y-%m-%d %H:%M:%S %Z')"          # shown in output header
FILE_STAMP="$(date +%Y%m%d-%H%M%S)"            # used in saved file names
SAVE=0

MODE=dump
NO_SECRETS=0
FORCE=0
DRY=0
INPUT="-"
T="~"   # literal tilde for display (works in bash 3.2 and 5)

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-secrets) NO_SECRETS=1 ;;
    --restore)    MODE=restore
                  if [[ $# -gt 1 && "$2" != --* ]]; then INPUT="$2"; shift; fi ;;
    --force)      FORCE=1 ;;
    --dry-run)    DRY=1 ;;
    --save)       SAVE=1 ;;
    -h|--help)    sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "$0"; exit 0 ;;
    *)            echo "Unknown option: $1  (see $(basename "$0") --help)" >&2; exit 2 ;;
  esac
  shift
done

if [[ $SAVE -eq 1 && "${MODE:-dump}" != restore ]]; then
  OUT="$PWD/bash-dump-$FILE_STAMP.txt"
  [[ "${CSV:-0}" -eq 1 ]] && OUT="${OUT%.txt}.csv"
  umask 077; exec > "$OUT"; echo "Saved: $OUT" >&2
fi

if [[ "$(uname)" == Darwin ]]; then
  perm_sym() { stat -f '%Sp' "$1"; }; perm_oct() { stat -f '%Lp' "$1"; }
else
  perm_sym() { stat -c '%A' "$1"; };  perm_oct() { stat -c '%a' "$1"; }
fi

SECRET_RE='(TOKEN|SECRET|PASSWORD|PASSWD|API_?KEY|ACCESS_KEY|PRIVATE_KEY|CREDENTIALS?)[A-Za-z0-9_]*='

# Paths allowed for restore (relative to ~)
allowed() {
  case "$1" in
    *..*) return 1 ;;
    .bash_profile|.bashrc|.bash_login|.bash_logout|.profile|.inputrc) return 0 ;;
    .bash_aliases|.bash_functions) return 0 ;;
    .bash/*|.bashrc.d/*|.oh-my-bash/custom/*) return 0 ;;
    *) return 1 ;;
  esac
}

list_files() {
  local f d
  for f in .bash_profile .bashrc .bash_login .bash_logout .profile .inputrc .bash_aliases .bash_functions; do
    [[ -f "$HOME/$f" ]] && echo "$HOME/$f"
  done
  for d in .bash .bashrc.d; do
    [[ -d "$HOME/$d" ]] && find "$HOME/$d" -type f ! -path '*/.git/*' ! -name '.DS_Store'
  done
  if [[ -d "$HOME/.oh-my-bash/custom" ]]; then
    # skip plugin/theme dirs that are git clones (reinstall those instead)
    find "$HOME/.oh-my-bash/custom" -type d -name .git -prune -o -type f -print \
      | while IFS= read -r f; do
          d="$(dirname "$f")"
          while [[ "$d" != "$HOME/.oh-my-bash/custom" ]]; do
            [[ -d "$d/.git" ]] && continue 2
            d="$(dirname "$d")"
          done
          case "$(basename "$f")" in .DS_Store|example.sh|example.*.sh) continue ;; esac
          echo "$f"
        done
  fi
  return 0
}

is_text() { [[ ! -s "$1" ]] || grep -Iq . "$1" 2>/dev/null; }

# ---------------------------------------------------------------- dump
dump() {
  local FILES=() f note rel
  while IFS= read -r f; do FILES+=("$f"); done < <(list_files | sort)
  [[ ${#FILES[@]} -gt 0 ]] || { echo "No bash config files found in $HOME" >&2; exit 0; }

  echo "# Generated: $NOW on $(hostname -s)"
  echo "===== bash files (${#FILES[@]})$([[ $NO_SECRETS -eq 1 ]] && echo ' - secrets masked, do not restore') ====="
  for f in "${FILES[@]}"; do
    note=""
    is_text "$f" || note=" (binary, skipped)"
    if [[ -z "$note" && $NO_SECRETS -eq 1 ]] && grep -Eq "$SECRET_RE" "$f"; then note=" (secrets masked)"; fi
    printf '%s  %s%s\n' "$(perm_sym "$f")" "${f/#$HOME/$T}" "$note"
  done
  echo

  for f in "${FILES[@]}"; do
    is_text "$f" || continue
    rel="${f/#$HOME/$T}"
    printf '===== BEGIN [%s %s] =====\n%s\n' "$(perm_sym "$f")" "$(perm_oct "$f")" "$rel"
    if [[ $NO_SECRETS -eq 1 ]]; then
      sed -E "s/(${SECRET_RE})[^[:space:];]*/\1***MASKED***/g" "$f"
    else
      cat "$f"
    fi
    [[ -s "$f" && "$(tail -c1 "$f" | od -An -c | tr -d ' ')" != '\n' ]] && echo
    printf '===== END %s =====\n\n' "$rel"
  done
}

# ---------------------------------------------------------------- restore
restore() {
  local line path mode target cur="" tmp="" created=0 skipped=0 want_path=0
  local re_begin='^===== BEGIN \[[^ ]+ ([0-7]{3,4})\] =====$'
  local re_end='^===== END (~/[^ ]+) ====='

  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ $NO_SECRETS -eq 0 && "$line" == *"secrets masked, do not restore"* ]]; then
      echo "REFUSE: this dump was made with --no-secrets (values are masked)" >&2; exit 1
    fi
    if [[ -z "$cur" && $want_path -eq 0 && "$line" =~ $re_begin ]]; then
      mode="${BASH_REMATCH[1]}"; want_path=1; continue
    fi
    if [[ $want_path -eq 1 ]]; then
      want_path=0; path="$line"
      # shellcheck disable=SC2088  # literal ~ in dump paths, not expansion
      if [[ "$path" != "~/"* ]] || ! allowed "${path#\~/}"; then
        echo "REFUSE: $path (not a bash config path)" >&2; cur="__skip__"; continue
      fi
      target="$HOME/${path#\~/}"
      if [[ -e "$target" && $FORCE -eq 0 ]]; then
        echo "exists, skip (use --force): $path"; skipped=$((skipped+1))
        cur="__skip__"; continue
      fi
      cur="$target"
      if [[ $DRY -eq 1 ]]; then
        echo "would create: $path (mode $mode)$([[ -e "$target" ]] && echo ', overwrite')"
      else
        mkdir -p "$(dirname "$target")"
        tmp="$(mktemp "$(dirname "$target")/.restore.XXXXXX")"
      fi
      continue
    fi

    if [[ -n "$cur" && "$line" =~ $re_end ]]; then
      if [[ "$cur" != "__skip__" && $DRY -eq 0 ]]; then
        if [[ -e "$cur" ]]; then
          cp -p "$cur" "$cur.bak-$FILE_STAMP"
          echo "backup:  ${cur/#$HOME/$T}.bak-$FILE_STAMP"
        fi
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

  if [[ -n "$tmp" && -f "$tmp" ]]; then rm -f "$tmp"; echo "WARN: truncated dump, last file not written" >&2; fi
  [[ $DRY -eq 0 ]] && echo "Done: $created created, $skipped skipped. Open a new terminal or run: exec bash -l"
  return 0
}

if [[ "$MODE" == "restore" ]]; then restore; else dump; fi
