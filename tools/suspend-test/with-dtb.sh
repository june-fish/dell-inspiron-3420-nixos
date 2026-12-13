#!/usr/bin/env bash
# with-dtb.sh DTB [STAGES...] : boot the SSD system once with DTB as
# current.dtb, run run-on-dell.sh STAGES there, report, restore the tree.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
dtb=$1; shift
O=(-o ControlPath=none -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o BatchMode=yes)
# Restore the good tree wherever we are (SSD system or the stick's live one).
restore='if [ -d /boot/EFI/dell-linux ]; then b=/boot; else mkdir -p /mnt/ssdboot; mountpoint -q /mnt/ssdboot || mount /dev/disk/by-label/DELLBOOT /mnt/ssdboot; b=/mnt/ssdboot; fi; cd $b/EFI/dell-linux && cp current-good.dtb current.dtb && sed -i "s/^pending=1$/pending=0/" grubenv && sync && echo "restored current.dtb ($b)"; cd /; [ $b = /mnt/ssdboot ] && umount /mnt/ssdboot; true'
# The next boot must be the SSD system. Trees without the Type-C nodes drop
# the stick off USB once the ADSP starts; then set the one-shot from the
# stick's own system after a detour.
ssd_next(){
  tools/boot-ssd-once.sh "$1" >/dev/null 2>&1 && return 0
  echo "stick not reachable, detour through the stick's system"
  local i; i=$(tools/dell-reboot.sh "" 900 | tail -n1); tools/boot-ssd-once.sh "$i" >/dev/null
}
ip=$(tools/dell-ip.sh)
scp -q "${O[@]}" "$dtb" "root@$ip:/tmp/variant.dtb"
ssh "${O[@]}" "root@$ip" 'set -e; if [ -d /boot/EFI/dell-linux ]; then b=/boot; else mkdir -p /mnt/ssdboot; mountpoint -q /mnt/ssdboot || mount /dev/disk/by-label/DELLBOOT /mnt/ssdboot; b=/mnt/ssdboot; fi; cd $b/EFI/dell-linux; cp current.dtb current-good.dtb; cp /tmp/variant.dtb current.dtb; sed -i "s/^pending=1$/pending=0/" grubenv; sync; cmp -s current.dtb /tmp/variant.dtb && echo "variant installed ($b)"; cd /; [ $b = /mnt/ssdboot ] && umount /mnt/ssdboot; true' || exit 1
ssd_next "$ip"
tools/dell-reboot.sh ssd 900 >/dev/null || echo "reboot helper: no ssd node seen"
ip=$(tools/dell-ip.sh)
# restore first, so a hang during the test leaves the good tree in place
ssh "${O[@]}" "root@$ip" "$restore"
ssh "${O[@]}" "root@$ip" 'grep -q dell.dt=ssd /proc/cmdline' || { echo "not on the SSD system: variant not tested"; exit 1; }
ssh "${O[@]}" "root@$ip" 'timeout 150 systemctl is-system-running --wait >/dev/null'
# If the variant keeps the stick, make a reset land on the SSD system again;
# if not, a reset lands on the stick's system, where the log is still readable.
tools/boot-ssd-once.sh "$ip" >/dev/null 2>&1 || echo "(stick gone in this tree: a reset will boot the stick)"
ssh "${O[@]}" "root@$ip" "cat > /root/suspend-test.sh; systemd-run --unit=dell-suspend-\$RANDOM --property=Type=oneshot --setenv=PATH=/run/current-system/sw/bin --no-block /run/current-system/sw/bin/bash /root/suspend-test.sh $*; cat /proc/sys/kernel/random/boot_id" < tools/suspend-test/run-on-dell.sh
for i in $(seq 1 40); do
  sleep 10
  o=$(ssh "${O[@]}" "root@$ip" 'cat /proc/sys/kernel/random/boot_id; grep -v -E "^\[|^[a-z_0-9]+ +(on|off)" /var/log/dell-suspend-test.log | tail -4' 2>/dev/null) || continue
  echo "$o" | grep -q -E " done$|refusing" && break
done
echo "$o"
