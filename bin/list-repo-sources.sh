#!/bin/bash
# list-repo-sources.sh - list git remotes + web (HTML) links for all repos under given roots.
#
# Usage:
#   list-repo-sources.sh                   scan ~/git ~/gitlab ~/github
#   list-repo-sources.sh ~/work ~/src      scan these roots instead
#   OUT_DIR=/tmp/x list-repo-sources.sh    write output elsewhere
#   list-repo-sources.sh --help            this help
#
# Output: repo-sources-YYYYMMDD-HHMMSS.{tsv,md} in $OUT_DIR (default ~/Documents/repo-sources)
#         plus latest copies repo-sources.tsv / repo-sources.md
set -euo pipefail

ROOTS=()
for a in "$@"; do
  case "$a" in
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "$0"; exit 0 ;;
    -*) echo "Unknown option: $a (see --help)" >&2; exit 2 ;;
    *)  ROOTS+=("$a") ;;
  esac
done
[[ ${#ROOTS[@]} -eq 0 ]] && ROOTS=("$HOME/git" "$HOME/gitlab" "$HOME/github")

OUT_DIR="${OUT_DIR:-$HOME/Documents/repo-sources}"
mkdir -p "$OUT_DIR"
FILE_STAMP="$(date +%Y%m%d-%H%M%S)"
NOW="$(date '+%Y-%m-%d %H:%M:%S %Z')"
TSV="$OUT_DIR/repo-sources-$FILE_STAMP.tsv"
MD="$OUT_DIR/repo-sources-$FILE_STAMP.md"

# Convert a git remote URL to a browsable https URL
to_web() {
  local u="$1" host path
  case "$u" in
    git@*:*)                       # git@github.com:owner/repo.git
      host="${u#git@}"; host="${host%%:*}"
      path="${u#*:}" ;;
    ssh://*)                       # ssh://git@host[:port]/owner/repo.git
      u="${u#ssh://}"; u="${u#*@}"
      host="${u%%/*}"; host="${host%%:*}"
      path="${u#*/}" ;;
    https://*|http://*)            # https://[user@]host/owner/repo.git
      u="${u#*://}"; u="${u#*@}"
      host="${u%%/*}"
      path="${u#*/}" ;;
    *) echo ""; return ;;          # local path or unknown scheme
  esac
  path="${path%.git}"; path="${path%/}"
  echo "https://$host/$path"
}

printf '# Generated: %s on %s\n' "$NOW" "$(hostname -s)" > "$TSV"
printf 'repo\tremote\tbranch\tremote_url\tweb_url\n' >> "$TSV"
{
  echo "# Repo sources"
  echo
  echo "Generated: $NOW on $(hostname -s)"
  echo
  echo "| Repo | Remote | Branch | Web | Clone URL |"
  echo "|---|---|---|---|---|"
} > "$MD"

T="~"
count=0
for root in "${ROOTS[@]}"; do
  [[ -d "$root" ]] || { echo "skip: $root (not found)" >&2; continue; }

  # Find repo roots (.git dir or file), don't descend into them
  while IFS= read -r gitpath; do
    repo="$(dirname "$gitpath")"
    rel="${repo/#$HOME/$T}"
    branch="$(git -C "$repo" symbolic-ref --short -q HEAD 2>/dev/null || echo detached)"

    remotes="$(git -C "$repo" remote 2>/dev/null || true)"
    if [[ -z "$remotes" ]]; then
      printf '%s\t-\t%s\t-\t-\n' "$rel" "$branch" >> "$TSV"
      printf '| %s | _(none)_ | %s | | |\n' "$rel" "$branch" >> "$MD"
      count=$((count+1)); continue
    fi

    for r in $remotes; do
      url="$(git -C "$repo" config --get "remote.$r.url" 2>/dev/null || true)"
      web="$(to_web "$url")"
      printf '%s\t%s\t%s\t%s\t%s\n' "$rel" "$r" "$branch" "$url" "$web" >> "$TSV"
      if [[ -n "$web" ]]; then
        printf '| %s | %s | %s | [link](%s) | `%s` |\n' "$rel" "$r" "$branch" "$web" "$url" >> "$MD"
      else
        printf '| %s | %s | %s | | `%s` |\n' "$rel" "$r" "$branch" "$url" >> "$MD"
      fi
    done
    count=$((count+1))
  done < <(find "$root" \( -name node_modules -o -name .terraform \) -prune -o \
                -name .git -print -prune 2>/dev/null | sort)
done

# keep a "latest" copy with a fixed name
cp "$TSV" "$OUT_DIR/repo-sources.tsv"
cp "$MD"  "$OUT_DIR/repo-sources.md"

echo "[$NOW] Found $count repos"
echo "  $TSV"
echo "  $MD"
echo "  (latest copies: repo-sources.tsv / repo-sources.md)"
