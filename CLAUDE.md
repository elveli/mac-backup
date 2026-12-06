# CLAUDE.md

Context for Claude working in this repo. See README.md for user-facing docs.

## Environment
- Users are comfortable with the CLI: concise answers, commands they can paste.
- macOS, interactive shell is **zsh** (no `interactivecomments`: do not put `#` comments in
  commands meant to be pasted at the prompt). Scripts themselves are `#!/bin/bash`.
- rclone lives at `/opt/homebrew/bin/rclone` (Apple Silicon; `/usr/local/bin` on Intel); scripts use `RCLONE=$(command -v rclone || echo /usr/local/bin/rclone)`.

## rclone setup
- `google-drive:` = Google Drive remote (own OAuth client).
- `gdrive-crypt:` = crypt remote over `google-drive:MacBackup` (standard filename + dir encryption).
- Layout: `gdrive-crypt:current/<dir>` mirror; `gdrive-crypt:archive/YYYY-MM-DD_HHMM/<dir>` via `--backup-dir`.
- Log: `~/Library/Logs/rclone-backup.log`.
- Drive quota is limited (hit `storageQuotaExceeded` once from a Lima VM disk) - keep big/regenerable
  stuff (caches, VM disks, package stores) out of `config/rclone/dotfiles-filter.txt`.
- Excluded files are NOT deleted from remote by `sync`; cleanup needs `--delete-excluded` (one-off, dry-run first)
  + `rclone purge` of `archive/<run>/dotfiles`, both with `--drive-use-trash=false` (Drive trash counts toward quota).
- `google-drive:` uses `scope = drive.appfolder`: `rclone cleanup` (EmptyTrash) fails with 403
  ACCESS_TOKEN_SCOPE_INSUFFICIENT. Never suggest it; empty trash in the web UI instead.

## Script conventions (keep consistent across bin/*.sh)
- Must run on macOS **bash 3.2**: no associative arrays, no `mapfile`; guard empty arrays under `set -u`
  (`${A[@]+"${A[@]}"}` or check `${#A[@]}`).
- Tilde display: use `T="~"` and `"${f/#$HOME/$T}"` (bash 3.2 keeps a literal `\~` with `\~`; bash 5 expands `~`).
- Portable stat: `uname` = Darwin -> `stat -f '%Sp'/'%Lp'`, else `stat -c '%A'/'%a'` (`stat -f` exists on Linux but means filesystem).
- `--help` prints the leading `#` comment block (`sed -n '2,/^[^#]/{...}'`), so usage lives in the header.
- Unknown `-*` options -> error + exit 2 (a typo like `--nosecrets` was once treated as a directory).
- Timestamps: output header `# Generated: <date %Z> on <host>`; `--save` writes `./<name>-YYYYMMDD-HHMMSS.txt`
  with umask 077; backup scripts log `[timestamp] START/sync/SKIP/END (Ns)` via `tee -a $LOG`.
- Backup scripts pass `"$@"` through to rclone (`--dry-run -P`, `--delete-excluded`), but handle
  `-h|--help` themselves first.
- Long-running scripts (backup-*.sh, anything launchd runs) wrap the body in `main() { ...; }`
  followed by `main "$@"; exit` **on one line**: bash reads scripts incrementally, and editing/git-pulling one
  mid-run once made it execute shifted bytes (`.DS_Store: command not found`). With `exit` on its own
  line, bash read it at the old offset after `main` returned and hit a syntax error in the edited file.
- `make lint` (bash -n + shellcheck -S warning) must pass; silence intentional hits inline with
  `# shellcheck disable=SCxxxx  # reason`.

## Dump/restore format (cat-ssh / cat-aws / cat-zsh / cat-bash)
```
# Generated: ...
===== Files in ~/.ssh (N) =====      <- listing, "-" prefix = skipped
===== BEGIN [-rw------- 600] =====
~/.ssh/id_ed25519                     <- path alone on its own line (easy copy)
...content...
===== END ~/.ssh/id_ed25519 =====
```
- Restore: only writes inside the tool's allowed paths, refuses `..`, skips existing unless `--force`,
  writes via temp file + `mv`, re-applies mode. cat-ssh/cat-aws back up the whole dir to `~/.X.bak-<stamp>`;
  cat-zsh/cat-bash back up each overwritten file and never chmod `$HOME`.
- cat-zsh/cat-bash `--no-secrets` masks `*TOKEN*|*SECRET*|*PASSWORD*|*API_KEY*...=` values and marks the dump
  "do not restore"; restore refuses such dumps.
- Files without trailing newline gain one on restore (accepted).

## Testing
No Mac in CI. Test on Linux with fake `HOME=/tmp/x` trees and stub `uname`/`plutil`/`brew`/`rclone`
in a temp `PATH`; run `make lint`; round-trip dump -> restore -> `cmp`.

## Never commit
Dump files, `rclone.conf`, crypt passwords, generated reports (see .gitignore).
