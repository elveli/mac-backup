#!/bin/bash
# clone-repos.sh - re-clone the repos listed by list-repo-sources.sh (new laptop).
#
# Usage:
#   clone-repos.sh repo-sources.tsv                  clone every repo that is missing
#   clone-repos.sh repo-sources.tsv --dry-run        show what would be cloned
#   clone-repos.sh repo-sources.tsv --match github   only repos whose path contains "github"
#   clone-repos.sh --help                            this help
#
# Each repo is cloned to its original path (~/github/x, ~/git/y) under its original
# remote name ("origin" preferred); extra remotes are added. If the listed branch
# exists on the remote it is checked out. Existing paths are skipped, so re-running
# is safe. Repos without a remote are reported as "no remote": they were never pushed
# anywhere and cannot be restored. Uncommitted / unpushed work is not in the backup.
set -euo pipefail

FILE=""; DRY=0; MATCH=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)    sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "$0"; exit 0 ;;
    -n|--dry-run) DRY=1 ;;
    --match)      MATCH="${2:?--match needs a value}"; shift ;;
    -*)           echo "Unknown option: $1 (see --help)" >&2; exit 2 ;;
    *)            FILE="$1" ;;
  esac
  shift
done
if [[ -z "$FILE" || ! -f "$FILE" ]]; then
  echo "Usage: clone-repos.sh <repo-sources.tsv> [--dry-run] [--match STR]  (see --help)" >&2
  exit 2
fi

T="~"   # literal tilde for display (bash 3.2 safe)
cloned=0; existing=0; noremote=0; failed=0
NOREMOTE_LIST=""

# Unique repo paths in file order (skip "# Generated" and the header line)
repos="$(awk -F'\t' '$1 !~ /^#/ && $1 != "repo" && NF >= 4 && !seen[$1]++ {print $1}' "$FILE")"

while IFS= read -r rel; do
  [[ -z "$rel" ]] && continue
  [[ -n "$MATCH" && "$rel" != *"$MATCH"* ]] && continue

  p="${rel#\\}"                         # older lists have a literal "\~"
  case "$p" in
    \~/*) dst="$HOME/${p#??}" ;;
    /*)   dst="$p" ;;
    *)    echo "skip (bad path): $rel" >&2; continue ;;
  esac
  show="$T/${p#??}"; [[ "$p" == /* ]] && show="$p"

  # Pick the primary remote (origin, else the first one); the rest become extras
  prim=""; prim_url=""; branch=""; extras=()
  while IFS=$'\t' read -r _ rname br url _; do
    branch="$br"
    [[ -z "$url" || "$url" == "-" ]] && continue
    if [[ "$rname" == origin ]]; then
      [[ -n "$prim" ]] && extras+=("$prim $prim_url")
      prim=origin; prim_url="$url"
    elif [[ -z "$prim" ]]; then
      prim="$rname"; prim_url="$url"
    else
      extras+=("$rname $url")
    fi
  done < <(R="$rel" awk -F'\t' '$1 == ENVIRON["R"]' "$FILE")

  if [[ -z "$prim" ]]; then
    echo "no remote:   $show (local only, not restorable)"
    noremote=$((noremote+1)); NOREMOTE_LIST="$NOREMOTE_LIST  $show"$'\n'
    continue
  fi
  if [[ -e "$dst" ]]; then
    echo "exists:      $show"; existing=$((existing+1)); continue
  fi
  if [[ $DRY -eq 1 ]]; then
    echo "would clone: $show <- $prim_url"; cloned=$((cloned+1)); continue
  fi

  echo "clone:       $show <- $prim_url"
  mkdir -p "$(dirname "$dst")"
  if git clone -q -o "$prim" "$prim_url" "$dst" </dev/null; then
    if [[ ${#extras[@]} -gt 0 ]]; then
      for e in "${extras[@]}"; do
        git -C "$dst" remote add "${e%% *}" "${e#* }" && echo "  + remote ${e%% *}"
      done
    fi
    if [[ "$branch" != detached && "$branch" != "$(git -C "$dst" symbolic-ref --short -q HEAD || true)" ]]; then
      git -C "$dst" checkout -q "$branch" 2>/dev/null \
        || echo "  note: branch $branch not on $prim, stayed on default"
    fi
    cloned=$((cloned+1))
  else
    echo "  FAILED: $show" >&2; failed=$((failed+1))
  fi
done <<< "$repos"

echo
[[ $DRY -eq 1 ]] && verb="would clone" || verb="cloned"
echo "$verb $cloned, existing $existing, no remote $noremote, failed $failed"
[[ -n "$NOREMOTE_LIST" ]] && printf 'Not restorable (no remote):\n%s' "$NOREMOTE_LIST"
[[ $failed -eq 0 ]]
