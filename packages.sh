#!/usr/bin/env bash
# Install all packages from the saved lists.
#   ./packages.sh           # install
#   ./packages.sh --save    # refresh the lists from this machine
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/packages"

if [[ "${1:-}" == "--save" ]]; then
  pacman -Qqen > "$DIR/pacman.txt"
  pacman -Qqem > "$DIR/aur.txt"
  {
    echo "# system units (enable with: sudo systemctl enable <unit>)"
    systemctl list-unit-files --state=enabled --no-legend --no-pager | awk '{print $1}'
    echo "# user units (enable with: systemctl --user enable <unit>)"
    systemctl --user list-unit-files --state=enabled --no-legend --no-pager | awk '{print "user:"$1}'
  } > "$DIR/services.txt"
  echo "Saved. Review with: git diff -- packages/"
  exit 0
fi

echo "==> official packages"
sudo pacman -S --needed - < "$DIR/pacman.txt"

if ! command -v yay >/dev/null; then
  echo "==> bootstrapping yay"
  tmp="$(mktemp -d)"
  git clone --depth 1 https://aur.archlinux.org/yay-bin.git "$tmp/yay-bin"
  (cd "$tmp/yay-bin" && makepkg -si --noconfirm)
  rm -rf "$tmp"
fi

echo "==> AUR packages"
command grep -vxE 'yay|yay-debug' "$DIR/aur.txt" | yay -S --needed -
