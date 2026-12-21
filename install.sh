#!/usr/bin/env bash
# Set up dotfiles for the current user (no root needed).
#   ./install.sh               # everything
#   ./install.sh zsh nvim      # only these stow packages
# Existing files that would conflict are moved to ~/.dotfiles-backup-<timestamp>/.
# System files (/etc) are separate: sudo system/install.sh
set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ALL_PACKAGES=(zsh git ssh nvim kitty fastfetch zed fontconfig gh bin claude agents backup)
# Packages whose target dirs also hold private or runtime files (keys, tokens,
# sessions, ~/.local/share). Never fold these into one directory symlink, or
# those files would be written into the repo working tree.
NO_FOLD=(ssh gh bin claude backup)
if (( $# )); then PACKAGES=("$@"); else PACKAGES=("${ALL_PACKAGES[@]}"); fi
BACKUP="$HOME/.dotfiles-backup-$(date +%Y%m%d-%H%M%S)"

say() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }

for cmd in git stow; do
  command -v "$cmd" >/dev/null || { warn "$cmd missing: sudo pacman -S --needed git stow"; exit 1; }
done
cd "$DOTFILES"

# --- oh-my-zsh + custom plugins (cloned, not installed via its script: that would overwrite .zshrc)
if [[ " ${PACKAGES[*]} " == *" zsh "* ]]; then
  say "oh-my-zsh"
  [[ -d "$HOME/.oh-my-zsh" ]] || git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git "$HOME/.oh-my-zsh"
  ZC="$HOME/.oh-my-zsh/custom/plugins"
  [[ -d "$ZC/zsh-autosuggestions" ]] || git clone --depth 1 https://github.com/zsh-users/zsh-autosuggestions "$ZC/zsh-autosuggestions"
  [[ -d "$ZC/zsh-syntax-highlighting" ]] || git clone --depth 1 https://github.com/zsh-users/zsh-syntax-highlighting "$ZC/zsh-syntax-highlighting"
  mkdir -p "$HOME/.zfunc"
  if command -v uv >/dev/null; then
    uv generate-shell-completion zsh > "$HOME/.zfunc/_uv"
    command -v uvx >/dev/null && uvx --generate-shell-completion zsh > "$HOME/.zfunc/_uvx"
  fi
  if [[ ! -f "$HOME/.secrets.zsh" ]]; then
    install -m 600 /dev/null "$HOME/.secrets.zsh"
    echo '# API keys — restore from Bitwarden. Never commit this file.' > "$HOME/.secrets.zsh"
    warn "created empty ~/.secrets.zsh, fill it from Bitwarden"
  fi
fi

# --- keep claude/.claude/skills/<name> links in sync with agents/.agents/skills/<name>
# (the skills CLI installs into ~/.agents/skills, which is this repo's agents package)
for d in agents/.agents/skills/*/; do
  n="$(basename "$d")"
  l="claude/.claude/skills/$n"
  [[ -e "$l" || -L "$l" ]] || ln -s "../../../agents/.agents/skills/$n" "$l"
done

# --- move conflicting real files out of the way
say "checking for conflicts"
for pkg in "${PACKAGES[@]}"; do
  [[ -d "$pkg" ]] || { warn "no package '$pkg'"; exit 1; }
  while IFS= read -r -d '' f; do
    rel="${f#"$pkg"/}"
    target="$HOME/$rel"
    if [[ -L "$target" ]]; then
      # A foreign symlink (e.g. made by the skills CLI) that resolves to the same
      # place as the package file is redundant: replace it with stow's link.
      if [[ "$(readlink "$target")" != *"/$(basename "$DOTFILES")/$pkg/"* ]] &&
         [[ -e "$target" && "$(realpath "$target")" == "$(realpath "$f")" ]]; then
        rm "$target"
      fi
      continue
    fi
    [[ -e "$target" ]] || continue
    # already reached through a stow-folded parent dir → it IS the repo file
    [[ "$(realpath "$target")" == "$(realpath "$f")" ]] && continue
    mkdir -p "$BACKUP/$(dirname "$rel")"
    mv "$target" "$BACKUP/$rel"
    warn "backed up ~/$rel"
  done < <(find "$pkg" \( -type f -o -type l \) -print0)
done

# --- stow
say "stowing: ${PACKAGES[*]}"
mkdir -p "$HOME/.config" "$HOME/.local/bin" "$HOME/.ssh" "$HOME/.claude"
chmod 700 "$HOME/.ssh"
fold=(); nofold=()
for p in "${PACKAGES[@]}"; do
  if [[ " ${NO_FOLD[*]} " == *" $p "* ]]; then nofold+=("$p"); else fold+=("$p"); fi
done
# plain stow (not -R): idempotent, and -R trips over the foreign ~/.claude/skills/* links
(( ${#fold[@]} ))   && stow -t "$HOME" "${fold[@]}"
(( ${#nofold[@]} )) && stow --no-folding -t "$HOME" "${nofold[@]}"

# --- KDE Plasma (copied, not stowed) — only on a full install
if (( $# == 0 )) && command -v plasmashell >/dev/null; then
  say "KDE Plasma configs"
  "$DOTFILES/kde/sync.sh" push
fi

# --- user services
if (( $# == 0 )) && [[ -f packages/services.txt ]]; then
  while read -r line; do
    [[ "$line" == user:* ]] || continue
    systemctl --user enable "${line#user:}" 2>/dev/null || true
  done < packages/services.txt
fi

# --- secret-scanning pre-commit hook for this repo
git -C "$DOTFILES" config core.hooksPath .githooks

say "done"
if [[ -d "$BACKUP" ]]; then echo "Backups of replaced files: $BACKUP"; fi
cat <<EOF

Next steps:
  1. sudo system/install.sh          # snapper, keyd, mkinitcpio, pacman, boot loader
  2. Restore from Bitwarden: ~/.ssh/id_ed25519 (chmod 600), GPG key, ~/.secrets.zsh
  3. gh auth login                   # recreates ~/.config/gh/hosts.yml
  4. exec zsh
See RECOVERY.md for the full checklist.
EOF
