# 🏠 Dotfiles

![Arch Linux](https://img.shields.io/badge/Arch_Linux-1793D1.svg?style=for-the-badge&logo=archlinux&logoColor=white)
![GNU Stow](https://img.shields.io/badge/GNU_Stow-2.4+-A42E2B.svg?style=for-the-badge&logo=gnu&logoColor=white)
![Neovim](https://img.shields.io/badge/Neovim-0.12+-57A143.svg?style=for-the-badge&logo=neovim&logoColor=white)
![KDE Plasma](https://img.shields.io/badge/KDE_Plasma-6-1D99F3.svg?style=for-the-badge&logo=kde&logoColor=white)
![Btrfs](https://img.shields.io/badge/Btrfs-snapper-F7A41D.svg?style=for-the-badge&logo=linux&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-green.svg?style=for-the-badge)

My **Arch Linux** setup: **zsh**, **Neovim (LazyVim)**, **kitty**, **KDE Plasma**, and a **btrfs + snapper** system with LUKS. User configs are symlinked with **GNU Stow**; system files under `/etc` are copied by a script. This repo is public and holds **no secrets**: keys and tokens live in Bitwarden.

## ✨ Features

- **One-command restore**: `./install.sh` clones oh-my-zsh + plugins, backs up conflicting files, and stows every package.
- **Stow packages**: each top-level folder mirrors `$HOME`, so editing `~/.zshrc` edits the repo directly.
- **System configs done safely**: snapper, snapper-rollback, keyd, mkinitcpio, pacman, and systemd-boot are installed as root-owned copies with a diff and a prompt per file.
- **KDE Plasma sync**: themes, window manager settings, and **all global shortcuts** are copied in and out with `kde/sync.sh` (KDE replaces symlinks on save).
- **Package lists**: every explicitly installed official and AUR package plus every enabled service, reinstallable with `./packages.sh`.
- **Secret guard**: a pre-commit hook runs gitleaks plus pattern checks and blocks keys, tokens, and history files.
- **Disaster runbook**: [RECOVERY.md](RECOVERY.md) goes from a blank disk to a working system; [docs/arch-btrfs-snapper.md](docs/arch-btrfs-snapper.md) covers snapshots and rollback.

## 🛠️ Tech Stack

| Area | Tools |
|---|---|
| Shell | [zsh](https://www.zsh.org/) + [oh-my-zsh](https://ohmyz.sh/), fzf, zoxide, eza, bat |
| Editors | [Neovim](https://neovim.io/) ([LazyVim](https://www.lazyvim.org/)), [Zed](https://zed.dev/) |
| Terminal | [kitty](https://sw.kovidgoyal.net/kitty/), [fastfetch](https://github.com/fastfetch-cli/fastfetch) |
| Desktop | [KDE Plasma 6](https://kde.org/plasma-desktop/), [keyd](https://github.com/rvaiya/keyd) (Caps Lock = Esc/Meta) |
| System | Btrfs, [snapper](http://snapper.io/) + snap-pac, snapper-rollback, systemd-boot, LUKS |
| AI tooling | Claude Code settings, agents, and skills |

## 📦 Installation

**Prerequisites:** Arch Linux, `git`, `stow`. For a full rebuild after losing a machine, follow [RECOVERY.md](RECOVERY.md).

1. Clone the repo:

   ```bash
   sudo pacman -S --needed git stow
   git clone https://github.com/itxmjr/dotfiles.git ~/dev/projects/dotfiles
   cd ~/dev/projects/dotfiles
   ```

2. Install packages (official, then AUR; bootstraps `yay` if missing):

   ```bash
   ./packages.sh
   ```

3. Link user configs:

   ```bash
   ./install.sh
   ```

4. Install system configs (shows a diff and asks before each file):

   ```bash
   sudo system/install.sh --dry-run   # preview
   sudo system/install.sh
   ```

5. Restore secrets from Bitwarden (see [RECOVERY.md](RECOVERY.md#3-restore-secrets-from-bitwarden)), then `exec zsh`.

## 🎮 Usage

| Task | Command |
|---|---|
| Link only some packages | `./install.sh zsh nvim` |
| Remove a package's links | `stow -D -t ~ nvim` |
| Save KDE settings into the repo | `kde/sync.sh pull` |
| Apply KDE settings from the repo | `kde/sync.sh push` |
| See KDE drift | `kde/sync.sh diff` |
| Save `/etc` changes into the repo | `sudo system/collect.sh` |
| Refresh package/service lists | `./packages.sh --save` |

**Adding a new config:** move it into a package folder that mirrors its path under `$HOME`, then stow it:

```bash
mkdir -p tmux/.config && mv ~/.config/tmux tmux/.config/
stow -t ~ tmux
```

Then add the package name to `ALL_PACKAGES` in `install.sh`.

> ⚠️ When stowing `ssh`, `gh`, `bin`, or `claude` by hand, always pass `--no-folding` (e.g. `stow --no-folding -t ~ ssh`). Otherwise, on a fresh home, stow links the whole directory to the repo, and private keys, tokens, or app data written there later would land inside this repo. `install.sh` does this for you. A new `/etc` file goes in `system/files.txt` (`<mode> <path>`), followed by `sudo system/collect.sh`.

## 🔐 Secrets

Nothing secret is committed, encrypted or not. These stay **out of git** and are restored from Bitwarden:

| Secret | Location |
|---|---|
| SSH key | `~/.ssh/id_ed25519` |
| GPG signing key | `gpg --import` (key `4F4229186AA10513`) |
| API keys | `~/.secrets.zsh` (sourced by `.zshrc`) |
| GitHub CLI token | recreated by `gh auth login` |

The pre-commit hook needs **gitleaks** (`sudo pacman -S gitleaks`); `install.sh` turns the hook on.

## 📂 Project Structure

```text
dotfiles/
├── zsh/            # .zshrc (oh-my-zsh, vi mode, aliases, CP helpers)
├── git/            # .gitconfig (GPG-signed commits)
├── ssh/            # .ssh/config only, never keys
├── nvim/           # .config/nvim (LazyVim)
├── kitty/          # .config/kitty
├── fastfetch/      # .config/fastfetch
├── zed/            # .config/zed (settings, keymap, tasks, themes)
├── fontconfig/     # .config/fontconfig
├── gh/             # .config/gh/config.yml (no hosts.yml/token)
├── bin/            # .local/bin scripts
├── claude/         # .claude settings, keybindings, agents, skill links
├── agents/         # .agents/skills (skills installed by the skills CLI)
├── kde/
│   ├── sync.sh     # pull/push/diff curated Plasma configs
│   ├── config/     # kdeglobals, kglobalshortcutsrc, kwinrc, ...
│   └── wallpapers/
├── system/
│   ├── files.txt   # /etc files to deploy: <mode> <path>
│   ├── collect.sh  # live /etc -> repo   (sudo)
│   ├── install.sh  # repo -> /etc, root-owned copies (sudo)
│   ├── root/       # the collected copies
│   └── reference/  # fstab, boot entries, btrfs layout (not installed)
├── packages/       # pacman.txt, aur.txt, services.txt
├── docs/           # arch-btrfs-snapper.md
├── .githooks/      # pre-commit secret scan
├── install.sh
├── packages.sh
└── RECOVERY.md
```

## 🤝 Contributing

These are personal configs, but suggestions are welcome:

1. Fork the repository.
2. Create your feature branch (`git checkout -b feature/AmazingFeature`).
3. Commit your changes (`git commit -m 'Add some AmazingFeature'`).
4. Push to the branch (`git push origin feature/AmazingFeature`).
5. Open a Pull Request.

## 📜 License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

---

## 🌐 Connect

<div align="center">

<a href="https://mjawad.tech"><img src="https://img.shields.io/badge/M%20Jawad-Portfolio-39ff14?style=for-the-badge&logo=googlechrome&logoColor=white&labelColor=000000" alt="Portfolio" /></a>
<a href="https://linkedin.com/in/itxmjr"><img src="https://img.shields.io/badge/LinkedIn-0A66C2?style=for-the-badge&logo=linkedin&logoColor=white" alt="LinkedIn" /></a>
<a href="https://github.com/itxmjr"><img src="https://img.shields.io/badge/GitHub-181717?style=for-the-badge&logo=github&logoColor=white" alt="GitHub" /></a>
<a href="https://youtube.com/@aibymjr"><img src="https://img.shields.io/badge/YouTube-FF0000?style=for-the-badge&logo=youtube&logoColor=white" alt="YouTube" /></a>
<a href="https://www.fiverr.com/aibymjr"><img src="https://img.shields.io/badge/Fiverr-1DBF73?style=for-the-badge&logo=fiverr&logoColor=white" alt="Fiverr" /></a>
<a href="https://www.upwork.com/freelancers/~011c75cbed1d1a6c4b"><img src="https://img.shields.io/badge/Upwork-14A800?style=for-the-badge&logo=upwork&logoColor=white" alt="Upwork" /></a>

<sub>Built with ❤️ by M Jawad ur Rehman.</sub>

</div>
