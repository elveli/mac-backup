# mac-backup

Personal macOS backup and migration toolkit. It does two jobs:

1. **Nightly encrypted backup** of a Mac to Google Drive with rclone (documents, downloads,
   `~/.ssh`, `~/.aws`, filtered dotfiles), keeping old versions in a dated archive.
2. **Moving to a new laptop**: get a working dev setup (SSH keys, git, all repos, shell config, apps)
   and your files onto a fresh Mac, then retire the old one safely.

> **Use at your own risk.** This is one person's setup, shared as an example. Read the scripts before
> running them, test a restore before you rely on the backup, and never commit dumps or `rclone.conf`
> (they hold keys, credentials and the crypt passwords). MIT licensed, see [LICENSE](LICENSE).

![Old laptop, Google Drive, GitHub/GitLab and new laptop, with the steps on each laptop](docs/migration.svg)

## Quick start

Nightly encrypted backup in four steps. The rest of this README explains each one in detail.

**You need:** a Mac with [Homebrew](https://brew.sh), a Google account, and your own Google OAuth
client ID + secret ([Google links](#google-links)). Publish the OAuth app, or the token expires
after 7 days ([why](#token-expired-invalid_grant)).

**1. Connect rclone to Google Drive.** A browser opens for the Google login.

```bash
brew install rclone
read -r "CID?Client ID: "; read -rs "CSEC?Client secret: "; echo
rclone config create google-drive drive client_id="$CID" client_secret="$CSEC" \
  scope=drive.appfolder root_folder_id=appDataFolder
unset CID CSEC
```

**2. Add the encrypted remote.** Pick two passwords and store them in a password manager: without
them the backup cannot be decrypted.

```bash
read -rs "P1?Crypt password: "; echo; read -rs "P2?Crypt salt: "; echo
rclone config create gdrive-crypt crypt remote=google-drive:MacBackup \
  filename_encryption=standard directory_name_encryption=true \
  password="$P1" password2="$P2" --obscure
unset P1 P2
```

**3. Install the scripts and the 02:00 nightly job.**

```bash
git clone git@github.com:<you>/mac-backup.git ~/github/mac-backup
cd ~/github/mac-backup
make install launchd status
```

Then give `/bin/bash` Full Disk Access (System Settings → Privacy & Security).

**4. Run it once and check.**

```bash
make backup-dry
make backup
make log
```

Done: it now runs every night. Next:

- What gets backed up and where: [How it works](#how-it-works)
- Add folders or excludes: [Choosing what to back up](#choosing-what-to-back-up)
- Checking on it, browsing the backup: [Daily use](#daily-use)
- Got a new Mac: [Moving to a new laptop](#moving-to-a-new-laptop)
- Backup fails with `invalid_grant`: [Token expired](#token-expired-invalid_grant)

## Contents

- [Quick start](#quick-start)
- [How it works](#how-it-works)
  - [Choosing what to back up](#choosing-what-to-back-up)
  - [Remote layout](#remote-layout)
- [Setup](#setup)
  - [1. rclone + remotes](#1-rclone--remotes)
  - [2. Install](#2-install)
- [Daily use](#daily-use)
  - [What was backed up recently](#what-was-backed-up-recently)
  - [Changing excludes](#changing-excludes)
  - [Drive trash](#drive-trash)
- [Moving to a new laptop](#moving-to-a-new-laptop)
  - [🔴 On the old laptop](#-on-the-old-laptop)
  - [🟢 On the new laptop](#-on-the-new-laptop)
  - [Timestamps and permissions](#timestamps-and-permissions)
  - [After the move](#after-the-move)
- [Troubleshooting](#troubleshooting)
  - [Token expired (invalid_grant)](#token-expired-invalid_grant)
- [Reference](#reference)
  - [Google links](#google-links)
  - [Repo layout](#repo-layout)
  - [Scripts](#scripts)
- [Security](#security)

## How it works

Data travels three ways, as in the picture above:

| What | Kept by | Restored on the new laptop with |
|---|---|---|
| `~/Documents`, `~/Documents_local`, `~/Downloads`, `~/.ssh`, `~/.aws` | `backup-gdrive.sh` → Drive (encrypted) | `rclone copy` |
| `~/.*` dotfiles (filtered), VS Code settings + extension list, VirtualBox config + `.vbox` files | `backup-dotfiles.sh` → Drive (encrypted) | `rclone copy`, `code --install-extension` |
| Git repos in `~/git`, `~/gitlab`, `~/github` | your git remotes; only the **list** (`repo-sources.tsv`) is on Drive | `clone-repos.sh` |
| `~/.ssh`, `~/.aws`, zsh + bash config, apps list, Brewfile | `make dump` → `~/Desktop/mac-dump`, moved by AirDrop/USB (migration only, unencrypted) | `cat-*.sh --restore`, `brew bundle` |

Both backup scripts run nightly at 02:00 via launchd and log to `~/Library/Logs/rclone-backup.log`.
`rclone sync` makes the remote match the local folder; anything it changes or deletes on the remote
moves to `archive/<run>/` instead of being lost. Caches, VM disks and package stores are excluded
to save Drive quota (`config/rclone/dotfiles-filter.txt`).

### Choosing what to back up

There is no config file; the lists live in the scripts. The scripts are symlinked into `~/bin`,
so an edit in the repo takes effect at the next run.

| To change | Edit | Default |
|---|---|---|
| Folders synced to Drive | `DIRS=(...)` in `bin/backup-gdrive.sh` (paths relative to `$HOME`) | `Documents Documents_local Downloads .ssh .aws` |
| Dotfiles included | `config/rclone/dotfiles-filter.txt` | all `~/.*` minus caches, VM disks, package stores |
| Repo roots in the repo list | `ROOTS=` in `bin/list-repo-sources.sh`, or pass roots as arguments | `~/git ~/gitlab ~/github` |
| VS Code / VirtualBox | fixed paths in `bin/backup-dotfiles.sh` | VS Code `User/` settings, VirtualBox config + `.vbox` |

A folder in `DIRS` that doesn't exist is logged as `SKIP`, not an error. Try a new or big folder with
`backup-gdrive.sh --dry-run -P` first: Drive quota is limited. Removing a folder from `DIRS` stops
syncing it but leaves its copy in `current/<dir>`; remove that with `rclone purge` if you need the space.

**Excludes:**

- **Folders in `DIRS`:** everything is backed up except `.DS_Store` and the AWS `sso/cache`, `cli/cache`
  (the `--exclude` lines in `bin/backup-gdrive.sh`; add more there).
- **Dotfiles:** `dotfiles-filter.txt` is an [rclone filter](https://rclone.org/filtering/) read top
  to bottom, first match wins: `- /.cache/**` excludes, the closing `+ /.*` / `+ /.*/**` / `- **`
  keep only hidden files and folders in `~`. Put new `-` lines above the `+` lines.
- **Already uploaded files stay on Drive** when you exclude them later; see
  [Changing excludes](#changing-excludes) to remove them and free the quota.
- Check what the filter keeps, with sizes: `rclone ncdu ~ --filter-from ~/.config/rclone/dotfiles-filter.txt`.

### Remote layout

```
gdrive-crypt:                         = google-drive:MacBackup (encrypted names + content)
├── current/                          mirror of the latest state
│   ├── Documents/
│   │   └── repo-sources/             repo list for clone-repos.sh
│   ├── Documents_local/
│   ├── Downloads/
│   ├── .ssh/
│   ├── .aws/
│   ├── dotfiles/                     filtered ~/.*
│   └── VirtualBox/
│       ├── Library/                  ~/Library/VirtualBox config
│       └── VMs/                      .vbox files from ~/VirtualBox VMs
└── archive/
    └── YYYY-MM-DD_HHMM/              files changed/deleted by each run, same tree as current/
        ├── Documents/
        ├── dotfiles/
        └── ...
```

## Setup

First-time setup on the Mac you want to back up. (On a new laptop, follow
[Moving to a new laptop](#moving-to-a-new-laptop) instead; it uses step 1 below.)

### 1. rclone + remotes

Install rclone (Homebrew, or the official binary; Homebrew puts it in `/opt/homebrew/bin` on Apple Silicon, `/usr/local/bin` on Intel), then create
a remote named `google-drive` of type `drive`, using your own OAuth client ID/secret. A browser opens
for the Google login: sign in with the account that owns the backup.

```bash
brew install rclone
read -r "CID?Client ID: "
read -rs "CSEC?Client secret: "; echo
rclone config create google-drive drive client_id="$CID" client_secret="$CSEC" \
  scope=drive.appfolder root_folder_id=appDataFolder
unset CID CSEC
```

`scope=drive.appfolder` and `root_folder_id=appDataFolder` must match the old laptop, or rclone sees an
empty Drive (the backup lives in rclone's hidden app folder). The old laptop shows its values, client
ID and secret with `rclone config show google-drive`.

Alternative on a new laptop: AirDrop the old laptop's `rclone.conf` (path: `rclone config file`) to the
same path and `chmod 600` it. It already holds the token and the crypt passwords, so no login and no
crypt step is needed. Treat it like the dump files; delete stray copies.

Encrypted remote on top of it (zsh syntax for `read`):

```bash
read -rs "P1?Crypt password: "; echo
read -rs "P2?Crypt salt (password2): "; echo
rclone config create gdrive-crypt crypt \
  remote=google-drive:MacBackup \
  filename_encryption=standard directory_name_encryption=true \
  password="$P1" password2="$P2" --obscure
unset P1 P2
```

Store both passwords in a password manager. Without them the backup cannot be decrypted.

Publish the OAuth app (Google Cloud Console → Google Auth Platform → Audience → **Publish app**;
older consoles: OAuth consent screen). While it is in "Testing", Google expires the token after
7 days and every backup fails with `invalid_grant`; see
[Token expired](#token-expired-invalid_grant).

### 2. Install

```bash
git clone git@github.com:<you>/mac-backup.git ~/github/mac-backup
cd ~/github/mac-backup
make install
make launchd
make status
```

`make install` symlinks the scripts and filter (runs `install.sh`), `make launchd` also installs the
nightly schedule, `make status` shows what is linked / a stale copy / missing. Run `make` for all
targets (`lint`, `backup`, `backup-dry`, `log`, `brewfile`, `dump`, `uninstall`).

Give `/bin/bash` Full Disk Access (System Settings → Privacy & Security) so launchd runs can read protected folders.

## Daily use

The nightly job needs no attention. To check on it or run it by hand:
`rclone about google-drive:` shows Drive quota (used / free / trashed); `rclone ncdu gdrive-crypt:`
browses what's in the backup (decrypted names, sizes per dir).

```bash
backup-gdrive.sh --dry-run -P
backup-dotfiles.sh -P
rclone size gdrive-crypt:
rclone ncdu gdrive-crypt:
rclone about google-drive:
rclone lsd gdrive-crypt:archive
rclone ncdu ~ --filter-from ~/.config/rclone/dotfiles-filter.txt
tail -50 ~/Library/Logs/rclone-backup.log
```

Decrypted browsing (local only):

```bash
rclone serve http gdrive-crypt: --addr 127.0.0.1:8080 --read-only
rclone rcd --rc-web-gui --rc-addr 127.0.0.1:5572
```

### What was backed up recently

The backup scripts log at INFO level, so every uploaded file is in the log:

```bash
grep -E 'Copied \((new|replaced)' ~/Library/Logs/rclone-backup.log | tail -50
```

Files on Drive changed in the last 24 hours, newest first. `--max-age` (`24h`, `7d`, `2026-12-01`)
filters on the file's modification time, which rclone copies from the Mac, so this shows recently
changed files rather than upload time. It decrypts every name, so narrow it to a subfolder such as
`gdrive-crypt:current/Documents` on a big tree:

```bash
rclone lsf -R --files-only --max-age 24h --format tp --separator '  ' gdrive-crypt:current | sort -r | head -50
```

What a run replaced or deleted: the old versions are in its `archive/<run>` folder (use the newest
name from the first command):

```bash
rclone lsd gdrive-crypt:archive | tail -5
rclone lsf -R --files-only gdrive-crypt:archive/<run>
```

### Changing excludes

Add `- /.something/**` above the `+` lines in `config/rclone/dotfiles-filter.txt`.
Already-uploaded files are **not** removed automatically. To clean them up (check the dry runs
first; `--drive-use-trash=false` deletes for good instead of filling the Drive trash, see
[Drive trash](#drive-trash)):

```bash
backup-dotfiles.sh --delete-excluded --dry-run
backup-dotfiles.sh --delete-excluded --drive-use-trash=false
rclone lsd gdrive-crypt:archive | tail -3
rclone purge gdrive-crypt:archive/<run>/dotfiles --dry-run
rclone purge gdrive-crypt:archive/<run>/dotfiles --drive-use-trash=false
```

`--delete-excluded` moves the removed files into that run's `archive/<run>/dotfiles`, so purging it
is what actually frees the quota.

### Drive trash

Files deleted on Drive (`purge`, `--delete-excluded`, old archive runs) go to the Drive trash unless
you pass `--drive-use-trash=false`, and the trash still counts toward quota (`Trashed:` in
`rclone about google-drive:`). `--drive-trashed-only` shows only trashed files, and it works through
the crypt remote, so names come out decrypted:

```bash
rclone size gdrive-crypt: --drive-trashed-only
rclone ncdu gdrive-crypt: --drive-trashed-only
```

**`rclone cleanup google-drive:` does not work here**: it fails with `403 ACCESS_TOKEN_SCOPE_INSUFFICIENT`.
Emptying the trash is a whole-Drive operation that needs the full `drive` scope, and this remote uses
`scope = drive.appfolder` (on purpose: rclone can only touch its own hidden folder). Instead:

- empty it in the Drive web UI (https://drive.google.com/drive/trash → Empty trash; other accounts:
  [Google links](#google-links)), or let Drive delete it after 30 days;
- avoid it in the first place: add `--drive-use-trash=false` to one-off deletes (`purge`,
  `--delete-excluded`).

To get something back from trash, either copy it out, or untrash it in place. Untrash needs the
encrypted path (`backend encode`) and runs on `google-drive:`; preview with `--dry-run` first:

```bash
rclone copy gdrive-crypt:current/dotfiles/.zshrc ~/restore --drive-trashed-only
rclone backend encode gdrive-crypt: current/dotfiles
rclone backend untrash google-drive:MacBackup/<encoded-path> --dry-run
rclone backend untrash google-drive:MacBackup/<encoded-path>
```

The Drive web UI can untrash too, but only shows encrypted names.

## Moving to a new laptop

The order matters: get SSH and git working first, then repos, shell config and apps, then the bulk
files from Drive, and only then turn the nightly backup on for the new laptop.

🔴 = run on the old laptop, 🟢 = run on the new laptop.

| 🔴 Old laptop | 🟢 New laptop |
|---|---|
| 1. Push every repo | 1. Homebrew, `rclone`, `git`, `gh` |
| 2. `make dump`, `make brewfile` | 2. rclone remotes (same crypt password + salt) |
| 3. `make backup` | 3. SSH keys |
| 4. AirDrop `~/Desktop/mac-dump` to the new laptop | 4. git config, `gh auth login` |
| | 5. This repo + all other repos |
| | 6. Restore the dumps (aws, zsh, bash), `brew bundle` |
| | 7. `rclone copy` Documents, Downloads, dotfiles |
| | 8. `make launchd`: nightly backup |
| **After the move:** remove the remote, delete the dumps | **After the move:** delete the dumps |

### 🔴 On the old laptop

`~/github`, `~/git` and `~/gitlab` are **not** in the backup: only the list of repos and remotes is
(`Documents/repo-sources/repo-sources.tsv`), and the repos are re-cloned from it. Uncommitted or
unpushed work, and repos with no remote, are not recoverable.

**🔴 1. Push every repo.**

**🔴 2. Dump and Brewfile.** `make dump` writes the ssh/aws/zsh/bash dumps, the apps list and a Brewfile
into `~/Desktop/mac-dump` (folder 700, files 600):

```bash
cd ~/github/mac-backup
make dump
make brewfile
```

`make brewfile` writes a second copy to `~/.homebrew/Brewfile`, which `make backup` (step 3) puts on
Drive: the fallback if the dump folder is lost.

`make dump` refuses a non-empty folder; use `make dump DUMP=/Volumes/<usb>/mac-dump` for
another location. What ends up in the folder:

| File | Made by | Contains | Restore with |
|---|---|---|---|
| `ssh-dump-*.txt` | `cat-ssh.sh --save` | all of `~/.ssh`, **incl. private keys** | `cat-ssh.sh --restore` |
| `aws-dump-*.txt` | `cat-aws.sh --save` | `~/.aws` config + credentials (no SSO/CLI token caches) | `cat-aws.sh --restore` |
| `zsh-dump-*.txt` | `cat-zsh.sh --save` | `.zshenv/.zprofile/.zshrc/.zlogin/.p10k.zsh`, aliases, `~/.zsh/**`, oh-my-zsh custom (no history) | `cat-zsh.sh --restore` |
| `bash-dump-*.txt` | `cat-bash.sh --save` | `.bash_profile/.bashrc/.profile/.inputrc`, bash aliases/functions, `~/.bash/**`, `~/.bashrc.d/**`, oh-my-bash custom (no history) | `cat-bash.sh --restore` |
| `apps-*.txt` | `list-apps.sh --save` | apps with version + source (App Store / brew / other), brew casks + formulae | nothing; checklist for .dmg / App Store installs |
| `Brewfile` | `brew bundle dump` | brew formulae, casks, taps (+ App Store apps if `mas` installed) | `brew bundle --file=...` |

**🔴 3. Final backup**, so Drive has the latest files, the repo list, `.ssh` and
`~/.homebrew/Brewfile` (written by `make brewfile`):

```bash
make backup
```

**🔴 4. Move the `mac-dump` folder.** The files are **unencrypted**. Use one of the options
below; never email, chat or iCloud.

**Option A: AirDrop** (both Macs side by side, Wi-Fi and Bluetooth on)

Both Macs end up with the folder at `~/Desktop/mac-dump`.

1. 🟢 New laptop: Finder → **AirDrop** in the sidebar → "Allow me to be discovered by:"
   **Everyone for 10 minutes** (Contacts Only works too if both Macs use the same Apple ID).
2. 🔴 Old laptop: Finder → **AirDrop** in the sidebar; the new laptop appears as an icon. Drag
   `mac-dump` from the Desktop onto that icon (the Share → AirDrop dialog with a "To:" field is
   harder to use). It shows "Sent" when done.
3. 🟢 New laptop: click **Accept** if asked (same Apple ID: accepted automatically). AirDrop always
   saves to `~/Downloads`; move it to the Desktop, then set discovery back to Contacts Only or No One:

   ```bash
   mv ~/Downloads/mac-dump ~/Desktop/
   ls -la ~/Desktop/mac-dump
   ```

**Option B: Drive** (encrypted by the crypt remote; use it when the Macs aren't side by side or the
old one gets wiped before the new one is ready)

🔴 Old laptop, upload:

```bash
rclone copy ~/Desktop/mac-dump gdrive-crypt:mac-dump
```

🟢 New laptop, download (after new-laptop step 2, rclone remotes):

```bash
rclone copy gdrive-crypt:mac-dump ~/Desktop/mac-dump
```

Keep the old laptop's nightly job running until the new laptop has taken over (🟢 step 8 below).

### 🟢 On the new laptop

> **Do not run `make launchd`, `make backup` or the backup scripts before step 7.** They make the
> remote match the local folders. On a fresh laptop, `backup-gdrive.sh` would move the remote
> `current/Documents` and `current/Downloads` into `archive/` (local ones are near-empty), and
> `backup-dotfiles.sh` would do the same to most of `current/dotfiles`.

Have ready from your password manager: the Google OAuth client ID/secret for the `google-drive`
remote, and the crypt password + salt.

1. 🟢 **Homebrew and tools** (Homebrew prints a line to add `brew` to PATH; run it):

   ```bash
   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
   brew install rclone git gh
   ```

2. 🟢 **rclone remotes.** rclone is installed (step 1); the OAuth app is already published. Pick one:

   **A. Copy `rclone.conf` from the old laptop** (easiest; no login, no passwords to type). 🔴 Old
   laptop: `~/.config/rclone/rclone.conf` (check with `rclone config file`) is in a hidden folder;
   this opens Finder with it selected, then drag it onto the new laptop in Finder → AirDrop:

   ```bash
   open -R ~/.config/rclone/rclone.conf
   ```

   🟢 New laptop:

   ```bash
   mkdir -p ~/.config/rclone
   mv ~/Downloads/rclone.conf ~/.config/rclone/
   chmod 600 ~/.config/rclone/rclone.conf
   ```

   **B. Create the remotes**: OAuth client ID/secret and crypt password/salt from your password
   manager. The first command opens a browser for the Google login; use the account that owns the
   backup.

   ```bash
   read -r "CID?Client ID: "
   read -rs "CSEC?Client secret: "; echo
   rclone config create google-drive drive client_id="$CID" client_secret="$CSEC" scope=drive.appfolder root_folder_id=appDataFolder
   unset CID CSEC
   read -rs "P1?Crypt password: "; echo
   read -rs "P2?Crypt salt (password2): "; echo
   rclone config create gdrive-crypt crypt remote=google-drive:MacBackup filename_encryption=standard directory_name_encryption=true password="$P1" password2="$P2" --obscure
   unset P1 P2
   ```

   Then check that decryption works (you should see `Documents`, `dotfiles`, `.ssh`, ...):

   ```bash
   rclone lsd gdrive-crypt:current
   ```

   Empty list: wrong `scope`/`root_folder_id` or wrong Google account. Errors or garbled names: wrong
   crypt password or salt.

3. 🟢 **SSH keys.** Drive doesn't keep file modes, so fix them after copying:

   ```bash
   rclone copy gdrive-crypt:current/.ssh ~/.ssh -P
   chmod 700 ~/.ssh
   find ~/.ssh -type f -exec chmod 600 {} +
   chmod 644 ~/.ssh/*.pub
   ssh -T git@github.com
   ```

   **Alternative from the dump:** restore `~/.ssh` from the `ssh-dump-*.txt` in
   `~/Desktop/mac-dump` instead; `cat-ssh.sh` sets the modes for you. You need this repo for
   `cat-ssh.sh`, but it's private and SSH doesn't work yet, so clone it over HTTPS with `gh` (choose
   **HTTPS** at `gh auth login`), then switch the remote to SSH:

   ```bash
   gh auth login
   gh repo clone <you>/mac-backup ~/github/mac-backup
   ~/github/mac-backup/bin/cat-ssh.sh --restore ~/Desktop/mac-dump/ssh-dump-*.txt --dry-run
   ~/github/mac-backup/bin/cat-ssh.sh --restore ~/Desktop/mac-dump/ssh-dump-*.txt
   ssh -T git@github.com
   git -C ~/github/mac-backup remote set-url origin git@github.com:<you>/mac-backup.git
   ```

   Then skip the `git clone` line in step 5 (the repo is already there).

4. 🟢 **git config and GitHub CLI:**

   ```bash
   rclone copy gdrive-crypt:current/dotfiles/.gitconfig ~
   rclone copy gdrive-crypt:current/dotfiles/.config/git ~/.config/git
   gh auth login
   ```

5. 🟢 **This repo, then all other repos** from the list. `install.sh` links the scripts into `~/bin`:

   ```bash
   git clone git@github.com:<you>/mac-backup.git ~/github/mac-backup
   ~/github/mac-backup/install.sh
   rclone copy gdrive-crypt:current/Documents/repo-sources/repo-sources.tsv ~/Documents/repo-sources
   ~/bin/clone-repos.sh ~/Documents/repo-sources/repo-sources.tsv --dry-run
   ~/bin/clone-repos.sh ~/Documents/repo-sources/repo-sources.tsv
   ```

6. 🟢 **Restore the dumps and apps** from `~/Desktop/mac-dump`. Install oh-my-zsh / plugins /
   powerlevel10k before the zsh restore:

   ```bash
   cd ~/Desktop/mac-dump
   ~/bin/cat-aws.sh --restore aws-dump-*.txt --dry-run
   ~/bin/cat-aws.sh --restore aws-dump-*.txt && aws sso login
   ~/bin/cat-zsh.sh --restore zsh-dump-*.txt --dry-run
   ~/bin/cat-bash.sh --restore bash-dump-*.txt --dry-run
   ~/bin/cat-bash.sh --restore bash-dump-*.txt
   ~/bin/cat-zsh.sh --restore zsh-dump-*.txt && exec zsh
   brew bundle --file=~/Desktop/mac-dump/Brewfile
   ```

   **The Brewfile only has what Homebrew installed.** Apps downloaded from a vendor's website
   (`.dmg`/`.pkg`, e.g. VS Code, VirtualBox, Docker Desktop) are not in it, and `brew bundle` doesn't
   warn about them. Check `apps-*.txt`: apps marked `other` came from outside Homebrew. Reinstall them
   as casks so the next `make brewfile` includes them:

   ```bash
   brew install --cask visual-studio-code virtualbox docker-desktop
   ```

   Use `apps-*.txt` as a checklist for App Store and `.dmg` installs. No dump? `~/.aws` is on Drive
   too: `rclone copy gdrive-crypt:current/.aws ~/.aws`, then `chmod 700 ~/.aws` and
   `chmod 600 ~/.aws/*`. The Brewfile is at `gdrive-crypt:current/dotfiles/.homebrew/Brewfile`.

   **Intel → Apple Silicon.** Homebrew lives in `/opt/homebrew` instead of `/usr/local`, so a
   hardcoded `/usr/local/bin/...` path in your config won't work (scripts here use `command -v`).
   Some entries in an old Brewfile will fail. Fix what has a replacement, comment out the rest, and
   re-run `brew bundle ... check` until it passes. Then run `make brewfile` to update the backed-up copy:

   | Failure | Why | Fix |
   |---|---|---|
   | `hyperkit` | Intel-only | drop; minikube runs on qemu / colima / podman |
   | `azure-cli` | moved from formula to cask | `cask "azure-cli"` |
   | `dog`, `fluxctl` | removed (abandoned / Flux v1) | `doggo`, `fluxcd` |
   | `serverless`, `rar` | disabled (license / Gatekeeper) | `npm i -g serverless`; The Unarchiver |
   | `epub-to-pdf` | cask gone | calibre: `ebook-convert in.epub out.pdf` |
   | uv tool fails to build | uv picks the newest Python, which wheels may not support yet | `uv tool install --python 3.13 <tool>` |
   | "taps are not trusted" | new tap trust check | `brew untap <tap>` if unused, else `brew trust <tap>` |
   | `Cask 'docker-desktop' conflicts with 'rancher'` | both ship the `docker` CLI and socket | keep one: `brew uninstall --cask --zap rancher`, then swap the line in the Brewfile |
   | uninstall: "Unable to remove some files" | macOS blocks the terminal app from deleting apps | give it App Management + Full Disk Access (Privacy & Security), restart it, `rm -rf` the app left in `/opt/homebrew/Caskroom/<cask>/<ver>/`, re-run with `--force` |

7. 🟢 **Files from Drive.** Copy what you want back; for dotfiles, pick individual files rather than
   the whole tree:

   ```bash
   rclone copy gdrive-crypt:current/Documents ~/Documents -P
   rclone copy gdrive-crypt:current/Documents_local ~/Documents_local -P
   rclone copy gdrive-crypt:current/Downloads ~/Downloads -P
   rclone lsf gdrive-crypt:current/dotfiles
   ```

   Modification times come back; creation dates and permissions don't, see
   [Timestamps and permissions](#timestamps-and-permissions).

   VS Code settings and extensions. VS Code is not in the Brewfile if it was installed from a `.dmg`,
   so install it first (skip if `/Applications/Visual Studio Code.app` exists). The full path to `code`
   works before the CLI is on PATH:

   ```bash
   brew install --cask visual-studio-code
   rclone copy gdrive-crypt:current/VSCode/User ~/Library/Application\ Support/Code/User -P
   rclone copy gdrive-crypt:current/dotfiles/.vscode/extensions.txt ~/.vscode
   xargs -n1 "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code" --install-extension < ~/.vscode/extensions.txt
   ```

8. 🟢 **Turn on the nightly backup.** Give `/bin/bash` Full Disk Access (System Settings → Privacy &
   Security), check the dry run only shows what you expect, then run it for real:

   ```bash
   cd ~/github/mac-backup
   make launchd
   make status
   make backup-dry
   make backup
   ```

### Timestamps and permissions

What survives the move (tested with rclone 1.76, Drive + crypt):

| Path | Modification time | Creation date | Permissions |
|---|---|---|---|
| rclone (`backup-*.sh` → Drive → `rclone copy`) | ✅ files and subfolders; the top folder you copy into gets the restore time | ❌ becomes the modification time | ❌ new files get 644; `chmod` `~/.ssh`, `~/.aws` as above |
| Dumps (`cat-*.sh --restore`) | ❌ restore time | ❌ | ✅ mode re-applied |
| Git repos (`clone-repos.sh`) | ❌ checkout time | ❌ | executable bit only |

The scripts deliberately don't use rclone's `-M`/`--metadata`. Drive does store the creation date and
mode with `-M`, but on download rclone restores only the mode, not the creation date, and it writes
Drive's own metadata (`user.owner` with your email, `user.starred`, ...) onto every file as xattrs.
Extended attributes and Finder tags are not kept either way.

### After the move

**🟢🔴 1. Delete the dumps** once everything works. 🟢 On the new laptop:

```bash
rm -P ~/Desktop/mac-dump/*
rmdir ~/Desktop/mac-dump
```

🔴 On the old laptop the same. If you used Drive (`--drive-use-trash=false`
deletes permanently instead of moving to the Drive trash):

```bash
rclone purge gdrive-crypt:mac-dump --drive-use-trash=false
```

**🔴 2. Remove the remote from the old laptop** once the new one runs the nightly backup (a successful
run in `~/Library/Logs/rclone-backup.log`). Do this before wiping or handing it on:

```bash
cd ~/github/mac-backup
make uninstall
rclone config delete gdrive-crypt
rclone config delete google-drive
rclone listremotes
rclone config file
```

`make uninstall` unloads the launchd job first, so the old laptop can't sync its stale state over the
new laptop's backup. `rclone config delete` removes the OAuth token and the obscured crypt passwords
from `rclone.conf`; `rclone listremotes` should print nothing, and `rclone config file` shows the path
if you want to `rm -P` it. Don't revoke the app under Google Account → Security → Third-party
connections: both laptops use the same OAuth client, so that would cut off the new one too.

**3. Optional: delete old backup data on Drive.** To free quota, drop the archived versions
(all runs, `current/` stays; or purge single `archive/<run>` dirs from before the move):

```bash
rclone lsd gdrive-crypt:archive
rclone purge gdrive-crypt:archive --dry-run
rclone purge gdrive-crypt:archive --drive-use-trash=false
```

To remove the whole backup (not reusing the remote at all), from either laptop while the remote still
exists. This cannot be undone; then delete the remotes as above on every Mac that has them:

```bash
rclone size gdrive-crypt:
rclone purge google-drive:MacBackup --dry-run
rclone purge google-drive:MacBackup --drive-use-trash=false
rclone about google-drive:
```

## Troubleshooting

### Token expired (invalid_grant)

Backups fail with `couldn't fetch token: invalid_grant: maybe token expired?` (check with
`grep invalid_grant ~/Library/Logs/rclone-backup.log | tail -1`). Usual cause: the OAuth app is
still in "Testing". Also happens after a password change or if the app's access was revoked in the
Google account.

**What "the OAuth app" is.** The `google-drive` remote uses your own OAuth client ID/secret
(`client_id` in `rclone.conf`). That client belongs to an "app" in a Google Cloud project; it's what
the Google sign-in screen shows ("... wants to access your Google Drive"). Every app has a
publishing status:

- **Testing** (default for new apps): only the listed test users can sign in, and Google expires
  their refresh token after **7 days**, so backups stop working a week after each login.
- **In production**: the token stays valid until revoked or the password changes.

"Publishing" just switches Testing → In production. It's one button, no review needed for personal use.

1. Publish the app once:
   1. Open https://console.cloud.google.com, signed in with the account that created the OAuth client.
      This is a normal Google login, separate from rclone's (possibly expired) token.
   2. Pick the project at the top. Not sure which? Under **APIs & Services → Credentials** the
      client ID matches `client_id` in `rclone config show google-drive`.

   **Don't know which account created it?** Google can't look that up from a client ID, but the
   digits before the `-` in `client_id` are the project number. Print it:

   ```bash
   rclone config show google-drive | sed -n 's/^client_id = \([0-9]*\)-.*/\1/p'
   ```

   Then open `https://console.cloud.google.com/home/dashboard?project=<number>` with each of your
   Google accounts (avatar top right → switch/add account). The account where the dashboard opens
   (instead of "You don't have permission" / "not found") owns the project. Searching each account's mailbox for
   `"Google Cloud"` (welcome/terms mails) can narrow it down. The project's account need not be the
   one holding the backup.

   If no account can open the project, create a new OAuth client in a project you control, publish
   it, then `rclone config` → edit `google-drive` → enter the new client ID/secret and log in again.
   The backup is unaffected: it stays in the Drive account you log in with, and the crypt passwords
   don't change.

   3. Go to **Google Auth Platform → Audience** (older consoles: **APIs & Services → OAuth consent
      screen**).
   4. Under *Publishing status: Testing*, click **Publish app** and confirm.

   At the next login Google may show "Google hasn't verified this app". Expected for a personal
   app: **Advanced → Go to (app name)**.
2. Get a new token. The browser asks for a Google account: pick the one that holds the backup.

   ```bash
   rclone config reconnect google-drive:
   rclone lsjson google-drive:MacBackup --stat -M
   rclone lsd gdrive-crypt:current
   ```

   Answer `Refresh token? y` and `Use web browser to automatically authenticate? y`, keep the
   terminal open, and finish the login in the tab rclone opens within a few minutes. Success shows
   "Success" in the browser and `Got code` in the terminal.

   **Browser shows `127.0.0.1 refused to connect` (ERR_CONNECTION_REFUSED)** after login, on a URL
   like `http://127.0.0.1:53682/?state=...&code=...`: Google login worked, but rclone wasn't
   listening any more. `reconnect` runs a small web server on port 53682 only while it waits; the
   terminal was closed, the command cancelled or timed out, or you used an old browser tab. The
   `code` is single-use and short-lived, so don't reuse it (or paste it anywhere); run `reconnect`
   again. If the browser is on another machine than rclone (e.g. over SSH), answer `n` to the web
   browser question and follow the `rclone authorize ...` instructions it prints.

   `lsjson` shows the owning account under `Metadata.owner`. `MacBackup` not found means you picked
   the wrong account (the remote uses `scope = drive.appfolder`, so the backup lives in rclone's
   hidden app folder of one account and is not visible in the Drive web UI); reconnect again.
3. Re-run the backup: `make backup`.

## Reference

### Google links

Each opens the browser's default Google account. For another signed-in account insert `/u/1/`,
`/u/2/`, ... (e.g. `https://drive.google.com/drive/u/1/trash`) and check the avatar top right.

| What | Link | Notes |
|---|---|---|
| Drive trash | https://drive.google.com/drive/trash | Empty trash here (`rclone cleanup` can't, see [Drive trash](#drive-trash)). "Bin" in UK/EU English. |
| Drive → Manage apps | https://drive.google.com/drive/settings | **Manage apps** shows the rclone app and its *hidden app data* size (= the backup). **Never** click "Delete hidden app data": it wipes the whole backup. |
| Third-party connections | https://myaccount.google.com/connections | Apps with access to your Drive. Don't revoke rclone: it cuts off every Mac using the remote. |
| OAuth client (ID/secret) | https://console.cloud.google.com/apis/credentials | Pick the project at the top; the client ID matches `client_id` in `rclone config show google-drive`. |
| Publish the OAuth app | https://console.cloud.google.com/auth/audience | Testing → In production, so tokens don't expire after 7 days ([Token expired](#token-expired-invalid_grant)). |
| Project dashboard | `https://console.cloud.google.com/home/dashboard?project=<number>` | `<number>` from `rclone config show google-drive \| sed -n 's/^client_id = \([0-9]*\)-.*/\1/p'` |

Which account owns the backup: `rclone lsjson google-drive: --max-depth 1 -M | grep -m1 -A3 '"owner"'`.

### Repo layout

```
mac-backup/
├── bin/
│   ├── backup-gdrive.sh        Sync Documents, Documents_local, Downloads, .ssh, .aws to gdrive-crypt:
│   ├── backup-dotfiles.sh      Sync ~/.* (filtered) + VirtualBox config/.vbox files to gdrive-crypt:
│   ├── list-repo-sources.sh    List git remotes + web links for repos in ~/git ~/gitlab ~/github
│   ├── cat-ssh.sh              Dump / restore ~/.ssh          (--no-private, --save, --restore)
│   ├── cat-aws.sh              Dump / restore ~/.aws          (--no-secrets, --save, --restore)
│   ├── cat-zsh.sh              Dump / restore zsh config      (--no-secrets masks values, --restore)
│   ├── cat-bash.sh             Dump / restore bash config     (--no-secrets masks values, --restore)
│   ├── list-apps.sh            Installed apps (version, source) + brew + App Store (--csv, --save)
│   └── clone-repos.sh          Re-clone repos from list-repo-sources.sh output (new laptop)
├── config/
│   └── rclone/
│       └── dotfiles-filter.txt Include/exclude rules for backup-dotfiles.sh
├── docs/
│   └── migration.svg           Overview picture in this README
├── launchd/
│   └── local.mac-backup.rclone-backup.plist  Nightly 02:00 run of both backup scripts
├── install.sh                  Symlink scripts to ~/bin and filter to ~/.config/rclone
└── Makefile                    make install / launchd / status / lint / backup ... (run make for the list)
```

### Scripts

Every script prints its usage with `--help`.

#### backup-gdrive.sh

Syncs the main folders to `gdrive-crypt:current/<dir>`; changed/deleted files go to
`gdrive-crypt:archive/YYYY-MM-DD_HHMM/`. Also refreshes the repo list (`list-repo-sources.sh`).
Extra flags are passed to rclone.

| Command | Does |
|---|---|
| `backup-gdrive.sh` | run backup |
| `backup-gdrive.sh --dry-run -P` | show what would change, with progress |

#### backup-dotfiles.sh

Syncs `~/.*` (filtered by `~/.config/rclone/dotfiles-filter.txt`) to `gdrive-crypt:current/dotfiles`,
plus VirtualBox config and `.vbox` files. Extra flags are passed to rclone.

VS Code: it first writes `code --list-extensions` to `~/.vscode/extensions.txt` (synced with the
dotfiles; only rewritten when the list changes), then syncs `settings.json`, `keybindings.json`,
`tasks.json`, `mcp.json` and `snippets/` from `~/Library/Application Support/Code/User` to
`gdrive-crypt:current/VSCode/User`. Caches and `workspaceStorage` are not backed up. If VS Code's
`code` CLI isn't found, the list is skipped and logged.

| Command | Does |
|---|---|
| `backup-dotfiles.sh` | run backup |
| `backup-dotfiles.sh --dry-run -P` | show what would change |
| `backup-dotfiles.sh --delete-excluded` | also remove newly excluded files from remote |

#### cat-ssh.sh / cat-aws.sh

Dump `~/.ssh` or `~/.aws` to stdout as one text file, or restore from such a dump. `cat-aws.sh`
always skips `sso/cache` and `cli/cache`. Same options for both (`--no-private` for ssh,
`--no-secrets` for aws):

| Command | Does |
|---|---|
| `cat-ssh.sh` | print everything, **incl. private keys** |
| `cat-ssh.sh --no-private` | only public keys, config, known_hosts |
| `cat-aws.sh --no-secrets` | skip files with secret keys/tokens |
| `cat-ssh.sh --no-private \| pbcopy` | copy to clipboard without secrets |
| `cat-ssh.sh --save` | save to `./ssh-dump-YYYYMMDD-HHMMSS.txt` (mode 600) |
| `cat-ssh.sh --restore ssh-dump.txt --dry-run` | show what would be created |
| `cat-ssh.sh --restore ssh-dump.txt` | create files with original permissions |
| `cat-ssh.sh --restore ssh-dump.txt --force` | overwrite existing files |
| `pbpaste \| cat-ssh.sh --restore` | restore from clipboard |

Restore copies the existing dir to `~/.ssh.bak-<timestamp>` / `~/.aws.bak-<timestamp>` first and
sets the dir to 700. After `cat-aws.sh --restore`, run `aws sso login`.

#### cat-zsh.sh

Dump / restore zsh config: `~/.zshenv ~/.zprofile ~/.zshrc ~/.zlogin ~/.zlogout ~/.p10k.zsh`,
`~/.aliases ~/.zsh_aliases ~/.zsh_functions ~/.zsh/**`, and your own files in `~/.oh-my-zsh/custom/**`
(plugin git clones skipped). Never includes history, `.zcompdump*` or `.zsh_sessions`.

| Command | Does |
|---|---|
| `cat-zsh.sh` | print everything |
| `cat-zsh.sh --no-secrets` | mask values of TOKEN/SECRET/PASSWORD/KEY vars (such a dump can't be restored) |
| `cat-zsh.sh --save` | save to `./zsh-dump-YYYYMMDD-HHMMSS.txt` (mode 600) |
| `cat-zsh.sh --restore zsh-dump.txt --dry-run` | show what would be created |
| `cat-zsh.sh --restore zsh-dump.txt` | create files with original permissions |
| `cat-zsh.sh --restore zsh-dump.txt --force` | overwrite; old file kept as `<file>.bak-<timestamp>` |
| `pbpaste \| cat-zsh.sh --restore` | restore from clipboard |

Install oh-my-zsh / plugins / powerlevel10k before restoring, then `exec zsh`.

#### cat-bash.sh

Same as `cat-zsh.sh`, for bash: `~/.bash_profile ~/.bashrc ~/.bash_login ~/.bash_logout ~/.profile
~/.inputrc`, `~/.bash_aliases ~/.bash_functions ~/.bash/** ~/.bashrc.d/**`, and your own files in
`~/.oh-my-bash/custom/**` (plugin git clones skipped). `~/.aliases` is shared with zsh and lives in
`cat-zsh.sh`. Never includes `.bash_history` or `.bash_sessions`.

| Command | Does |
|---|---|
| `cat-bash.sh` | print everything |
| `cat-bash.sh --no-secrets` | mask values of TOKEN/SECRET/PASSWORD/KEY vars (such a dump can't be restored) |
| `cat-bash.sh --save` | save to `./bash-dump-YYYYMMDD-HHMMSS.txt` (mode 600) |
| `cat-bash.sh --restore bash-dump.txt --dry-run` | show what would be created |
| `cat-bash.sh --restore bash-dump.txt` | create files with original permissions |
| `cat-bash.sh --restore bash-dump.txt --force` | overwrite; old file kept as `<file>.bak-<timestamp>` |
| `pbpaste \| cat-bash.sh --restore` | restore from clipboard |

Install oh-my-bash / plugins (if you use them) before restoring, then `exec bash -l`.

#### list-apps.sh

Lists apps in `/Applications` and `~/Applications` with version and source (`app-store`, `brew`,
`apple`, `other`), plus Homebrew casks/formulae and App Store apps.

| Command | Does |
|---|---|
| `list-apps.sh` | full report |
| `list-apps.sh --system` | also include Apple system apps |
| `list-apps.sh --csv` | apps only, as CSV (name,version,source,path) |
| `list-apps.sh --save` | save to `./apps-YYYYMMDD-HHMMSS.txt` (mode 600) |

#### list-repo-sources.sh

Lists git remotes and web links for every repo under the given roots. Writes
`repo-sources-YYYYMMDD-HHMMSS.{tsv,md}` plus latest copies `repo-sources.{tsv,md}` to `$OUT_DIR`
(default `~/Documents/repo-sources`, which `backup-gdrive.sh` backs up).

| Command | Does |
|---|---|
| `list-repo-sources.sh` | scan `~/git ~/gitlab ~/github` |
| `list-repo-sources.sh ~/work ~/src` | scan these roots instead |
| `OUT_DIR=/tmp/x list-repo-sources.sh` | write output elsewhere |

#### clone-repos.sh

Re-clones the repos listed in `repo-sources.tsv` (from `list-repo-sources.sh`) to their original
paths. Prefers the `origin` remote, adds the other remotes, checks out the listed branch if it exists
on the remote. Existing paths are skipped, so re-running is safe. Repos with no remote are reported as
not restorable.

| Command | Does |
|---|---|
| `clone-repos.sh repo-sources.tsv --dry-run` | show what would be cloned |
| `clone-repos.sh repo-sources.tsv` | clone every missing repo |
| `clone-repos.sh repo-sources.tsv --match github` | only repos whose path contains `github` |

#### install.sh

Symlinks `bin/*.sh` into `~/bin` and the filter into `~/.config/rclone`. Existing non-symlink files
are moved to `<file>.bak-<timestamp>`.

| Command | Does |
|---|---|
| `./install.sh` | (re)link scripts and filter |
| `./install.sh --launchd` | also copy + load the nightly 02:00 launchd job |

## Security

- Dump files contain private keys / access keys in clear text and are gitignored. Never commit them or `rclone.conf`.
- Use `--no-private` / `--no-secrets` when sharing output.
- Keep the web GUI / `serve http` bound to `127.0.0.1`.
