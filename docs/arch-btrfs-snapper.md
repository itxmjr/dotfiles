# Arch + Btrfs Snapshot Guide (snapper + snap-pac)

Automatic pre/post snapshots around every `pacman` transaction, small footprint, rollback without GRUB.

**My layout:** root on btrfs inside LUKS (`/dev/mapper/root`), subvolumes `@`, `@.snapshots`, `@home`, `@log`, `@pkg`. `/boot` is a separate vfat partition (`UUID=A1C5-E196`). Btrfs root UUID: `e2cd85db-70c4-4c94-bdf9-24c3c37c44b2`.

---

## 1. Checks (what I had before)

```bash
findmnt -no FSTYPE /                       # confirm btrfs
sudo btrfs subvolume list /                # show subvolume layout (@, @.snapshots, ...)
pacman -Qs 'snapper|timeshift|snap-pac|grub-btrfs'   # any snapshot tools? (empty = none)
sudo btrfs subvolume list -s /             # existing snapshots? (empty = none)
```

## 2. Install

```bash
sudo pacman -S snapper snap-pac            # snap-pac = auto pre/post snapshot on every pacman run
```

## 3. Create the config (works around the existing `@.snapshots`)

```bash
sudo umount /.snapshots                    # unmount my existing snapshot subvolume
sudo rmdir /.snapshots                     # snapper needs the path free
sudo snapper -c root create-config /       # creates config + its own nested .snapshots
sudo btrfs subvolume delete /.snapshots    # remove snapper's nested one, I use @.snapshots
sudo mkdir /.snapshots                     # recreate the mountpoint
sudo mount -a                              # remount @.snapshots from fstab
sudo chmod 750 /.snapshots                 # restrict access
findmnt /.snapshots                        # must show subvol=/@.snapshots
sudo snapper list-configs                  # should list: root  /
```

## 4. Keep it small

```bash
sudo sed -i \
  -e 's/^TIMELINE_CREATE=.*/TIMELINE_CREATE="no"/' \
  -e 's/^NUMBER_CLEANUP=.*/NUMBER_CLEANUP="yes"/' \
  -e 's/^NUMBER_LIMIT=.*/NUMBER_LIMIT="5"/' \
  -e 's/^NUMBER_LIMIT_IMPORTANT=.*/NUMBER_LIMIT_IMPORTANT="3"/' \
  -e 's/^SPACE_LIMIT=.*/SPACE_LIMIT="0.2"/' \
  /etc/snapper/configs/root                # no hourly snaps, keep 5, cap at 20% of disk

sudo grep -E '^(TIMELINE_CREATE|NUMBER_CLEANUP|NUMBER_LIMIT|NUMBER_LIMIT_IMPORTANT|SPACE_LIMIT)=' /etc/snapper/configs/root
                                           # verify (needs sudo, file is root-only)
sudo systemctl enable --now snapper-cleanup.timer   # auto-delete old snapshots
```

## 5. Rollback tool (no GRUB needed)

```bash
yay -S snapper-rollback                    # AUR helper for @ / @.snapshots layouts
sudo mkdir -p /btrfs                       # where the btrfs top level gets mounted
findmnt -no UUID /                         # btrfs UUID for fstab
```

Add to `/etc/fstab` (I used `sudo nvim /etc/fstab`):

```
UUID=e2cd85db-70c4-4c94-bdf9-24c3c37c44b2  /btrfs  btrfs  subvolid=5,noauto  0 0
```

```bash
sudo mount /btrfs && ls /btrfs && sudo umount /btrfs   # test: should list @ @.snapshots @home @log @pkg
```

Fix the tool's config (defaults did NOT match my layout):

```bash
sudo sed -i \
  -e 's/^subvol_snapshots = .*/subvol_snapshots = @.snapshots/' \
  -e 's|^mountpoint = .*|mountpoint = /btrfs|' \
  /etc/snapper-rollback.conf               # default was @snapshots and /btrfsroot

grep -E '^(subvol_main|subvol_snapshots|mountpoint)' /etc/snapper-rollback.conf
                                           # expect: @ , @.snapshots , /btrfs
```

Optional: in `/etc/snapper-rollback.conf` uncomment `dev = /dev/mapper/root` so it can auto-mount the btrfs root.

## 6. One more check (so a rollback can boot)

```bash
grep -n ' / ' /etc/fstab                   # look at the root (/) line
```

If the root line has `subvolid=256`, remove only that option and keep `subvol=/@`. A rolled-back `@` gets a new subvolume ID, so a hard-coded ID can break boot. (`@home`, `@log`, `@pkg`, `@.snapshots` are never replaced, leave them.)

## 7. Test

```bash
sudo snapper -c root list                  # pairs from installs show here
sudo pacman -S cowsay                      # small package -> creates pre/post pair
sudo pacman -Rns cowsay                    # removal -> another pair
sudo snapper -c root list                  # confirm new pairs with pacman command as description
```

Already confirmed: installing snapper-rollback created pair `1` (pre) and `2` (post).

---

## Daily use

```bash
sudo pacman -Syu                           # snapshots happen automatically before + after
sudo snapper -c root list                  # see snapshots (pre = state BEFORE the change)
sudo btrfs filesystem du -s /.snapshots/*/snapshot   # real space per snapshot
sudo btrfs filesystem usage /              # overall free space
sudo snapper -c root delete <number>       # manually delete one if needed
```

---

## If something breaks

**Rule:** roll back to the **pre** snapshot of the bad update (the state before it).

### A. System still boots (broken app, bad config, bad package)

```bash
sudo snapper -c root list                  # find the pre number before the bad update, e.g. 42
sudo snapper-rollback 42                   # new writable @ from snapshot 42, old @ kept as backup
sudo reboot
```

After reboot, if the update included a **kernel**:

```bash
sudo pacman -S linux                       # make /boot kernel match restored modules
```

Don't run `pacman -Sy` alone, and don't update again until the cause is known (check the Arch news page and the package's bug reports).

### B. System won't boot (Arch live USB, no tool needed)

```bash
lsblk -f                                   # find the crypto_LUKS partition and the vfat /boot partition
cryptsetup open /dev/<luks-partition> root # unlock LUKS (it becomes /dev/mapper/root)
mkdir -p /btrfs
mount -o subvolid=5 /dev/mapper/root /btrfs   # mount btrfs top level

ls /btrfs/@.snapshots                      # snapshot numbers
mv /btrfs/@ /btrfs/@.broken                # keep the broken root, don't delete yet
btrfs subvolume snapshot /btrfs/@.snapshots/<number>/snapshot /btrfs/@
                                           # NO -r flag: new @ must be writable
```

Then fix the kernel mismatch from a chroot:

```bash
umount /btrfs
mount -o subvol=@ /dev/mapper/root /mnt
mount -o subvol=@home /dev/mapper/root /mnt/home
mount /dev/<boot-partition> /mnt/boot      # the vfat one from lsblk -f (fstab comment says /dev/sda1)
arch-chroot /mnt
pacman -S linux                            # kernel matches restored modules
exit
umount -R /mnt
reboot
```

### C. After a successful rollback

```bash
sudo btrfs subvolume list /                # find the old broken root kept as backup
# once everything is confirmed fine, delete it to free space:
sudo btrfs subvolume delete <path-shown-in-list>
```

(In case B the leftover is `/btrfs/@.broken`, delete it the same way from the top-level mount.)

---

## Limits to remember

- Only `@` is rolled back. `@home` (my files), `@log`, `@pkg` stay as they are.
- `/boot` is outside the snapshots, so after any rollback reinstall `linux` as shown above.
- Snapshots are on the same disk. They protect against bad updates, not disk failure or deleted files. Keep real backups of `@home` separately.
- Snapper may briefly keep a few more than 5 after heavy updating. That's normal.
- No boot-menu snapshots without grub-btrfs, so a non-booting system needs the live USB steps above.
- Do a dry run of the live USB steps once (up to the `ls /btrfs/@.snapshots` line) while things work, so the emergency isn't the first time.
