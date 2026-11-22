#!/usr/bin/env bash
# Copy live system files INTO the repo (run after changing anything in /etc).
#   sudo system/collect.sh
# Needs root because /etc/snapper/configs/root is root-only. Copies are chowned
# back to the repo owner so git can manage them.
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Run with sudo: sudo $0" >&2; exit 1; }

SYS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OWNER="$(stat -c %U:%G "$SYS")"

while read -r mode path; do
  [[ -z "${mode:-}" || "$mode" == \#* ]] && continue
  if [[ -f "$path" ]]; then
    install -D -m 644 "$path" "$SYS/root$path"
    echo "  <- $path"
  else
    echo "  !! missing: $path" >&2
  fi
done < "$SYS/files.txt"

mkdir -p "$SYS/reference"
while read -r pattern; do
  [[ -z "$pattern" || "$pattern" == \#* ]] && continue
  for path in $pattern; do        # glob expansion intended
    [[ -f "$path" ]] || continue
    install -D -m 644 "$path" "$SYS/reference$path"
    echo "  <- $path (reference)"
  done
done < "$SYS/reference.txt"

# Btrfs subvolume layout, for rebuilding the disk by hand.
{
  echo "# btrfs subvolumes (collected $(date -I))"
  btrfs subvolume list / | grep -v '@.snapshots/' || true
  echo
  echo "# mounts"
  findmnt -t btrfs,vfat -o TARGET,SOURCE,FSTYPE,OPTIONS
} > "$SYS/reference/btrfs-layout.txt"

chown -R "$OWNER" "$SYS/root" "$SYS/reference"
echo "Done. Review with: git diff -- system/"
