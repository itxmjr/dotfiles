#!/usr/bin/env bash
# Copy-sync curated KDE Plasma configs between ~/.config and this repo.
# KDE writes its rc files atomically (temp file + rename), which would replace
# stow symlinks with regular files, so these are copied instead of stowed.
#
#   kde/sync.sh pull   # ~/.config  -> repo   (after changing settings in Plasma)
#   kde/sync.sh push   # repo       -> ~/.config (new machine; log out/in afterwards)
#   kde/sync.sh diff   # show what differs
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/config"
LIVE_DIR="${XDG_CONFIG_HOME:-$HOME/.config}"

# Keep this list to settings that are portable between machines.
# Deliberately excluded: plasma-org.kde.plasma.desktop-appletsrc, plasmashellrc,
# kwinoutputconfig.json (panel/monitor layout, machine specific) and *staterc files.
FILES=(
  kdeglobals          # theme, colors, fonts, default apps
  kglobalshortcutsrc  # ALL global keyboard shortcuts
  kwinrc              # window manager, virtual desktops, effects
  kcminputrc          # mouse/touchpad/keyboard repeat, cursor theme
  kscreenlockerrc
  ksmserverrc         # session restore behaviour
  powerdevilrc
  plasmarc
  plasma-localerc
  ktimezonedrc
  dolphinrc
  konsolerc
  katerc
  katevirc
  spectaclerc
  kwalletrc
  mimeapps.list       # default applications
  gtk-3.0/settings.ini
  gtk-4.0/settings.ini
)

copy() { # src dst arrow
  if [[ -f "$1" ]]; then
    mkdir -p "$(dirname "$2")"
    cp -p "$1" "$2"
    echo "  $3 ${1#"$HOME"/}"
  fi
}

# Keys that only record personal history (file paths, recent items): stripped on pull.
SCRUB='^(last[A-Za-z]*Location|Recent[A-Za-z ]*|recent[A-Za-z]*)='

# Wallpaper used by plasmarc/kscreenlockerrc (paths are absolute, same username assumed).
WALL_REPO="$(dirname "$REPO_DIR")/wallpapers"
WALL_LIVE="$HOME/Documents/Configs"

case "${1:-}" in
  pull) for f in "${FILES[@]}"; do
          copy "$LIVE_DIR/$f" "$REPO_DIR/$f" "<-"
          [[ -f "$REPO_DIR/$f" ]] && sed -i -E "/$SCRUB/d" "$REPO_DIR/$f"
        done
        mkdir -p "$WALL_REPO"
        for w in "Black Arch.png" "arch logo.png" "arch logo purple.png"; do
          [[ -f "$WALL_LIVE/$w" ]] && cp -p "$WALL_LIVE/$w" "$WALL_REPO/"
        done ;;
  push) for f in "${FILES[@]}"; do copy "$REPO_DIR/$f" "$LIVE_DIR/$f" "->"; done
        mkdir -p "$WALL_LIVE" && cp -pn "$WALL_REPO"/* "$WALL_LIVE/" 2>/dev/null || true
        echo "Set the desktop wallpaper once in Plasma (panel/desktop layout is not synced)."
        echo "Log out and back in to apply all KDE settings." ;;
  diff) for f in "${FILES[@]}"; do
          [[ -f "$REPO_DIR/$f" || -f "$LIVE_DIR/$f" ]] &&
            diff -u --label "repo/$f" --label "live/$f" "$REPO_DIR/$f" "$LIVE_DIR/$f" 2>/dev/null || true
        done ;;
  *) echo "usage: $0 pull|push|diff" >&2; exit 1 ;;
esac
