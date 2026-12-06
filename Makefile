# Makefile - manage the mac-backup scripts. Run "make" for the list of targets.
# GNU make 3.81 (macOS default) compatible.

SHELL    := /bin/bash
REPO     := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
BIN_DIR  := $(HOME)/bin
SCRIPTS  := $(wildcard bin/*.sh) install.sh
FILTER   := $(HOME)/.config/rclone/dotfiles-filter.txt
LABEL    := local.mac-backup.rclone-backup
PLIST    := $(HOME)/Library/LaunchAgents/$(LABEL).plist
LOG      := $(HOME)/Library/Logs/rclone-backup.log
DUMP     ?= $(HOME)/Desktop/mac-dump

.DEFAULT_GOAL := help
.PHONY: help install launchd uninstall status lint check backup backup-dry log brewfile dump

help: ## show this help
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-12s %s\n", $$1, $$2}'

install: ## symlink bin/*.sh to ~/bin and the filter to ~/.config/rclone
	@./install.sh

launchd: ## install + (re)load the nightly 02:00 launchd job
	@./install.sh --launchd

uninstall: ## remove symlinks that point into this repo and unload launchd
	@for f in bin/*.sh; do \
	  dst="$(BIN_DIR)/$$(basename $$f)"; \
	  if [[ -L "$$dst" && "$$(readlink "$$dst")" == "$(REPO)/$$f" ]]; then rm "$$dst"; echo "removed: $$dst"; fi; \
	done
	@if [[ -L "$(FILTER)" && "$$(readlink "$(FILTER)")" == "$(REPO)/config/rclone/dotfiles-filter.txt" ]]; then \
	  rm "$(FILTER)"; echo "removed: $(FILTER)"; fi
	@if [[ -f "$(PLIST)" ]]; then \
	  launchctl unload "$(PLIST)" 2>/dev/null || true; rm "$(PLIST)"; echo "removed: $(PLIST) (unloaded)"; fi

status: ## show which installed files are linked, plain copies, or missing
	@for f in bin/*.sh config/rclone/dotfiles-filter.txt; do \
	  case "$$f" in bin/*) dst="$(BIN_DIR)/$$(basename $$f)";; *) dst="$(FILTER)";; esac; \
	  if [[ -L "$$dst" && "$$(readlink "$$dst")" == "$(REPO)/$$f" ]]; then s="linked"; \
	  elif [[ -L "$$dst" ]]; then s="link -> $$(readlink "$$dst")"; \
	  elif [[ -e "$$dst" ]]; then if cmp -s "$$f" "$$dst"; then s="copy (same)"; else s="copy (DIFFERS)"; fi; \
	  else s="missing"; fi; \
	  printf "  %-16s %s\n" "$$s" "$${dst/#$$HOME/~}"; \
	done
	@if launchctl list $(LABEL) >/dev/null 2>&1; then echo "  launchd          $(LABEL) loaded"; \
	else echo "  launchd          $(LABEL) not loaded"; fi

lint: ## bash -n + shellcheck (warnings and up) on all scripts
	@for f in $(SCRIPTS); do bash -n "$$f" || exit 1; done; echo "bash -n: ok"
	@if command -v shellcheck >/dev/null; then shellcheck -S warning $(SCRIPTS) && echo "shellcheck: ok"; \
	else echo "shellcheck: not installed (brew install shellcheck)"; fi

check: lint ## alias for lint

backup: ## run both backups now (same as the nightly job)
	@bin/backup-gdrive.sh -P; bin/backup-dotfiles.sh -P

backup-dry: ## show what both backups would change
	@bin/backup-gdrive.sh --dry-run; bin/backup-dotfiles.sh --dry-run

log: ## show the last 50 log lines
	@tail -50 "$(LOG)"

brewfile: ## dump Homebrew packages to ~/.homebrew/Brewfile (backed up with dotfiles)
	@mkdir -p "$(HOME)/.homebrew" && brew bundle dump --file="$(HOME)/.homebrew/Brewfile" --force && echo "wrote ~/.homebrew/Brewfile"

dump: ## old laptop: ssh/aws/zsh/bash dumps + apps list + Brewfile into ~/Desktop/mac-dump (DUMP=dir)
	@if [[ -d "$(DUMP)" && -n "$$(ls -A "$(DUMP)")" ]]; then \
	  echo "$(DUMP) is not empty; empty it or pass DUMP=other-dir" >&2; exit 1; fi
	@umask 077; mkdir -p "$(DUMP)"; chmod 700 "$(DUMP)"
	@cd "$(DUMP)" && "$(REPO)/bin/cat-ssh.sh" --save && "$(REPO)/bin/cat-aws.sh" --save \
	  && "$(REPO)/bin/cat-zsh.sh" --save && "$(REPO)/bin/cat-bash.sh" --save \
	  && "$(REPO)/bin/list-apps.sh" --save
	@if command -v brew >/dev/null; then umask 077; \
	  brew bundle dump --file="$(DUMP)/Brewfile" --force && echo "Saved: $(DUMP)/Brewfile"; fi
	@echo; ls -l "$(DUMP)"; echo
	@echo "Next: AirDrop the folder (Finder > right-click > Share > AirDrop),"
	@echo "  or: rclone copy \"$(DUMP)\" gdrive-crypt:mac-dump"
	@echo "Holds private keys + credentials in clear text: delete it after restoring (see README)."
