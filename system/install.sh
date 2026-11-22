#!/usr/bin/env bash
# Install system files FROM the repo onto this machine, as root-owned copies.
#   sudo system/install.sh             # asks before overwriting each changed file
#   sudo system/install.sh --dry-run   # only show diffs
#   sudo system/install.sh --yes       # no prompts
# Files are copied (not symlinked) on purpose: root-run configs such as keyd's
# toggle-led.py must not be editable by your normal user.
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Run with sudo: sudo $0 $*" >&2; exit 1; }

SYS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(dirname "$SYS")"
DRY=0; YES=0
for a in "$@"; do
  case "$a" in --dry-run) DRY=1 ;; --yes|-y) YES=1 ;; *) echo "unknown arg: $a" >&2; exit 1 ;; esac
done

changed=()
while read -r mode path; do
  [[ -z "${mode:-}" || "$mode" == \#* ]] && continue
  src="$SYS/root$path"
  [[ -f "$src" ]] || { echo "  !! not in repo (run collect.sh first): $path" >&2; continue; }
  if [[ -f "$path" ]] && cmp -s "$src" "$path"; then
    echo "  == $path"
    continue
  fi
  echo "  ** $path differs:"
  diff -u --label "live$path" --label "repo$path" "$path" "$src" 2>/dev/null || true
  (( DRY )) && continue
  if (( ! YES )); then
    read -r -p "     install $path? [y/N] " ans </dev/tty
    [[ "$ans" == [yY]* ]] || continue
  fi
  [[ -f "$path" ]] && cp -p "$path" "$path.pre-dotfiles"
  install -D -o root -g root -m "$mode" "$src" "$path"
  changed+=("$path")
  echo "     installed (old copy: $path.pre-dotfiles)"
done < "$SYS/files.txt"

(( DRY )) && { echo "Dry run: nothing changed."; exit 0; }

# Follow-up actions for files that need them
for p in "${changed[@]}"; do
  case "$p" in
    /etc/mkinitcpio.conf)     echo "Rebuilding initramfs..."; mkinitcpio -P ;;
    /etc/keyd/default.conf)   systemctl restart keyd || true ;;
  esac
done

# Snapper sanity check
if ! findmnt -n /.snapshots >/dev/null; then
  echo "⚠ /.snapshots is not mounted. Set up the @.snapshots subvolume first:"
  echo "  see docs/arch-btrfs-snapper.md, section 3."
fi

# Enable system services listed in packages/services.txt (template units skipped)
if [[ -f "$REPO/packages/services.txt" ]]; then
  while read -r unit; do
    [[ -z "$unit" || "$unit" == \#* || "$unit" == user:* || "$unit" == *@.* ]] && continue
    if systemctl cat "$unit" >/dev/null 2>&1; then
      systemctl is-enabled -q "$unit" 2>/dev/null || { systemctl enable "$unit" && echo "  enabled $unit"; }
    else
      echo "  !! unit not installed yet: $unit"
    fi
  done < "$REPO/packages/services.txt"
fi
echo "System install done."
