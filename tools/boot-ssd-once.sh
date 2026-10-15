#!/usr/bin/env bash
# boot-ssd-once.sh [IP]: make the boot stick's GRUB start the SSD system
# (entry `ssd`) on the next boot only. Run against the live system booted
# from the stick (the stick's FAT must be writable: `known-good` entry, or
# any entry since the Type-C tree keeps the stick on USB). The firmware
# ignores `efibootmgr --bootnext`, so this is how to reach the SSD with the
# stick plugged in. Then reboot (tools/dell-reboot.sh ssd).
set -euo pipefail
cd "$(dirname "$0")/.."
ip=${1:-$(tools/dell-ip.sh)}
O=(-o ControlPath=none -o ControlMaster=no -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o BatchMode=yes)
G=$(nix build --no-link --print-out-paths nixpkgs#grub2_efi | head -n1)
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
ssh "${O[@]}" "root@$ip" 'mkdir -p /mnt/stick; mountpoint -q /mnt/stick || mount -t vfat /dev/disk/by-label/DELLLIVE /mnt/stick; grep -q -- "--id ssd {" /mnt/stick/EFI/BOOT/grub.cfg && grep -q oneshot /mnt/stick/EFI/BOOT/grub.cfg' ||
  { echo "the stick's grub.cfg has no ssd entry / oneshot support"; exit 1; }
scp -q "${O[@]}" "root@$ip:/mnt/stick/EFI/BOOT/grubenv" "$D/grubenv"
"$G/bin/grub-editenv" "$D/grubenv" set oneshot=ssd
"$G/bin/grub-editenv" "$D/grubenv" list
scp -q "${O[@]}" "$D/grubenv" "root@$ip:/mnt/stick/EFI/BOOT/grubenv"
ssh "${O[@]}" "root@$ip" 'sync; umount /mnt/stick'
