# 🚑 Recovery: from a blank disk to my setup

Use this if the laptop is lost, stolen, or the disk dies. Do the "Before disaster" part **now**.

## 0. Before disaster (do this today)

Store these in **Bitwarden** (secure notes / attachments). Nothing here is in git.

- [ ] SSH key: `~/.ssh/id_ed25519` and `id_ed25519.pub`
- [ ] GPG key: `gpg --export-secret-keys --armor 4F4229186AA10513 > gpg-secret.asc`, attach it, then `shred -u gpg-secret.asc`
- [ ] GPG revocation certificate: `~/.gnupg/openpgp-revocs.d/EB85E8906233B74BC93044B24F4229186AA10513.rev`
- [ ] Contents of `~/.secrets.zsh` (API keys)
- [ ] Project env files that hold credentials (e.g. `~/env`)
- [ ] Bitwarden itself: master password memorised + 2FA recovery code written on paper
- [ ] restic password: `~/.config/mjr-backup/password` as a secure note "restic mjr-backup". Without it no backup can be read

Snapper snapshots live on the same disk and die with it, so `mjr-backup` keeps encrypted copies of `$HOME` **off this laptop**:

| Where | How often | Command |
|---|---|---|
| External SSD (label `mjr-backup`, kept away from the laptop bag) | weekly, by hand | plug in, open it in Dolphin, `mjr-backup run ssd`, unplug |
| Google Drive (15 GB free; rclone remote `gdrive`, scope `drive.file`) | daily, `mjr-backup-cloud.timer` | automatic; `mjr-backup list cloud` to see it |

It backs up all of `$HOME` except what reinstalls (`backup/.config/mjr-backup/excludes.txt`): folders not in git,
unpushed branches, stashes, `.env` files and `~/.claude` are all in it. Each run first writes the rebuild lists
(packages, pipx/uv/npm/cargo tools, every repo with its remote and its unpushed work) to
`~/.local/state/mjr-backup/inventory/`.

One-time setup:

```bash
# SSD: format it once (this ERASES it; check the device by its size in lsblk first)
lsblk -o NAME,SIZE,MODEL,TRAN            # the USB one, about 119G; say it is /dev/sdX
sudo mkfs.ext4 -L mjr-backup /dev/sdX    # whole disk, or /dev/sdX1 if it has one partition
# plug it in again, open it in Dolphin (mounts at /run/media/$USER/mjr-backup), then:
sudo chown "$USER": /run/media/$USER/mjr-backup
mjr-backup init ssd                      # creates the password file the first time: put it in Bitwarden
mjr-backup run ssd

# Google Drive (opens the browser to sign in; drive.file = rclone sees only the files it made)
rclone config create gdrive drive scope=drive.file
mjr-backup init cloud && mjr-backup run cloud
systemctl --user enable --now mjr-backup-cloud.timer
```

The backup is encrypted by restic before it leaves the laptop, so the SSD needs no LUKS and Google can't read it.
Check now and then: `mjr-backup check ssd`, `mjr-backup check cloud`.

**If the laptop is stolen:** revoke the SSH key and any tokens on GitHub (*Settings → SSH keys / Developer settings → tokens*), rotate API keys, and revoke the GPG key if the disk might not have been encrypted.

## 1. Base install (Arch ISO)

Layout to recreate: GPT, **vfat `/boot`** (systemd-boot), **LUKS** partition opened as `root`, btrfs inside it with subvolumes:

| Subvolume | Mount | Notes |
|---|---|---|
| `@` | `/` | rolled back by snapper |
| `@home` | `/home` | |
| `@.snapshots` | `/.snapshots` | snapper storage |
| `@log` | `/var/log` | |
| `@pkg` | `/var/cache/pacman/pkg` | |
| top level (id 5) | `/btrfs` | `noauto`, for snapper-rollback |

Mount options: `rw,relatime,compress=zstd:3,ssd,space_cache=v2`. Use `subvol=/@` (not `subvolid=`) for `/` so rollbacks boot.
`archinstall` with the btrfs + LUKS profile gets close; compare with `system/reference/` afterwards (fstab, boot entries, `btrfs-layout.txt`).

The mkinitcpio HOOKS need `encrypt` (in `system/root/etc/mkinitcpio.conf`).

## 2. Dotfiles

```bash
sudo pacman -S --needed git stow
git clone https://github.com/itxmjr/dotfiles.git ~/dev/projects/dotfiles
cd ~/dev/projects/dotfiles
./packages.sh                     # pacman + AUR packages
./install.sh                      # user configs (stow), oh-my-zsh, KDE, user services
sudo system/install.sh --dry-run  # review /etc changes
sudo system/install.sh            # snapper, keyd, mkinitcpio, pacman, boot loader, services
```

Snapper on a fresh install needs the `@.snapshots` dance first: [docs/arch-btrfs-snapper.md](docs/arch-btrfs-snapper.md), sections 3 and 5.

## 3. Restore secrets from Bitwarden

```bash
# SSH
install -m 600 /dev/stdin ~/.ssh/id_ed25519      # paste key, Ctrl+D
ssh-keygen -y -f ~/.ssh/id_ed25519 > ~/.ssh/id_ed25519.pub
ssh -T git@github.com                            # test

# GPG (commit signing)
gpg --import gpg-secret.asc && shred -u gpg-secret.asc
gpg --edit-key 4F4229186AA10513 trust            # choose 5 = ultimate

# API keys
nvim ~/.secrets.zsh && chmod 600 ~/.secrets.zsh

# GitHub CLI
gh auth login
```

Then switch the repo remote to SSH: `git remote set-url origin git@github.com:itxmjr/dotfiles`.

### 3b. Restore your files from the backup

```bash
sudo pacman -S --needed restic rclone
install -Dm600 /dev/stdin ~/.config/mjr-backup/password   # paste the restic password from Bitwarden, Ctrl+D
# from the SSD (plug in, open in Dolphin):
mjr-backup list ssd
mjr-backup restore ssd ~/restore
# or from Google Drive (sign in again first):
rclone config create gdrive drive scope=drive.file
mjr-backup restore cloud ~/restore
# check ~/restore/home/<user>/, then copy it into place:
rsync -a ~/restore/home/$USER/ ~/
```

One folder only: `mjr-backup restore ssd ~/restore /home/$USER/dev/docs`. Reinstall the tools the backup skips
from the lists in `~/.local/state/mjr-backup/inventory/` (pipx.txt, uv-tools.txt, npm-global.txt, appimages.txt).

## 4. Finish

- [ ] `exec zsh` and confirm the prompt, fastfetch, and keybindings
- [ ] Open nvim once so lazy.nvim installs plugins from `lazy-lock.json`
- [ ] Log out and back in for KDE settings; set the wallpaper once (`~/Documents/Configs/Black Arch.png`)
- [ ] `sudo snapper -c root list` shows a pre/post pair after a `pacman -S`
- [ ] Do the live-USB dry run from docs/arch-btrfs-snapper.md, so a real emergency isn't the first time
