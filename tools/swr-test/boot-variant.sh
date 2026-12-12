#!/usr/bin/env bash
# boot-variant.sh DTB : boot the SSD system once with DTB as current.dtb.
# current.dtb is put back right after the boot, so the next reboot returns to
# the installed tree. A variant that boots without network is reset by the
# deadman (marker on DELLBOOT) and GRUB falls back to `previous`.
# Hold /tmp/dellimg-laptop.lock around this and the tests that follow.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
dtb=$1
O=(-o ControlPath=none -o ControlMaster=no -o ConnectTimeout=15 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o BatchMode=yes)
ip=$(tools/dell-ip.sh)
scp -q "${O[@]}" "$dtb" "root@$ip:/root/variant.dtb" || exit 1
old=$(ssh "${O[@]}" "root@$ip" 'set -e; cd /boot/EFI/dell-linux
  lsblk -o LABEL | grep -q DELLLIVE && { echo "stick present" >&2; exit 1; }
  grep -q "^pending=0" grubenv || { echo "pending is set" >&2; exit 1; }
  [ ! -e deadman ] || { echo "deadman marker already there (someone mid-test?)" >&2; exit 1; }
  cp current.dtb current-spk-good.dtb; cp /root/variant.dtb current.dtb; touch deadman; sync
  cmp -s current.dtb /root/variant.dtb; cat /proc/sys/kernel/random/boot_id') || exit 1
echo "variant installed; old boot $old"
# The reset cuts the connection without closing it: do not wait for ssh.
timeout 10 ssh "${O[@]}" "root@$ip" 'sync; echo b > /proc/sysrq-trigger' >/dev/null 2>&1
end=$((SECONDS+600)); new=
while [ $SECONDS -lt $end ]; do
  sleep 10
  ip=$(tools/dell-ip.sh); [ -n "$ip" ] || continue
  new=$(timeout 15 ssh "${O[@]}" "root@$ip" 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null)
  [ -n "$new" ] && [ "$new" != "$old" ] && break
  new=
done
[ -n "$new" ] || { echo "NO NEW BOOT SEEN"; exit 1; }
ssh "${O[@]}" "root@$ip" 'cd /boot/EFI/dell-linux && cp current-spk-good.dtb current.dtb && rm -f deadman current-spk-good.dtb && sync && echo "restored current.dtb"
  grep -o "init=[^ ]*" /proc/cmdline | cut -c1-60; grep pending grubenv; grep CmaTotal /proc/meminfo; echo 2 > /sys/class/backlight/backlight/brightness'
# Whether the variant is what booted (GRUB falls back to `previous` when it
# fails) has to be checked by the caller on a node the variant adds:
# /sys/firmware/fdt never compares equal to the file (the bootloader edits it).
