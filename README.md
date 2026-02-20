# 🏠 Dotfiles

Personal dotfiles managed with GNU Stow.

## 📋 Prerequisites

- Git
- GNU Stow
- Bash (for install scripts)

## 🚀 Quick Install

```bash
# Clone the repository
git clone https://github.com/YOUR_USERNAME/dotfiles.git ~/dotfiles

# Run installer
cd ~/dotfiles
./install.sh
📦 What's Included
Package	Description
bash	Bash configuration
zsh	Zsh configuration
git	Git configuration
nvim	Neovim configuration
tmux	Tmux configuration
alacritty	Alacritty terminal
starship	Starship prompt
scripts	Personal scripts
ssh	SSH config (no keys!)
🔧 Manual Package Installation
Bash

# Install specific packages only
stow -t ~ bash git nvim

# Reinstall (refresh) a package
stow -R -t ~ nvim

# Uninstall a package
stow -D -t ~ nvim
📁 Structure
text

~/dotfiles/
├── bash/
│   ├── .bashrc
│   ├── .bash_profile
│   └── .bash_aliases
├── git/
│   ├── .gitconfig
│   └── .gitignore_global
├── nvim/
│   └── .config/
│       └── nvim/
│           └── init.lua
├── install.sh
├── uninstall.sh
├── packages.sh
└── README.md
🔐 Handling Secrets
Machine-specific configs go in .local files:

~/.gitconfig.local - Git credentials
~/.bashrc.local - Machine-specific bash settings
These files are sourced but NOT tracked in git.

🆕 New Machine Setup
Install git and stow
Clone this repo
Run ./install.sh
Run ./packages.sh to install tools
Create .local files for secrets
🔄 Updating
Bash

cd ~/dotfiles
git pull
stow -R -t ~ PACKAGE_NAME
⚠️ Troubleshooting
Conflicts with existing files
Bash

# The install script backs up existing files to:
# ~/.dotfiles-backup-TIMESTAMP/
Stow complains about conflicts
Bash

# Check what's conflicting
stow -n -v -t ~ PACKAGE_NAME

# Force adopt existing files into dotfiles
stow --adopt -t ~ PACKAGE_NAME
git diff  # Review changes
