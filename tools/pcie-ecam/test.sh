#!/usr/bin/env bash
# test.sh VARIANT.dtb : boot the SSD system once with VARIANT as current.dtb,
# report the NVMe link and read speed, then put the known-good tree back.
# A failed boot (no root) resets through the watchdog (open_timeout 300 s);
# the stick's live system then comes up and the restore runs there.
# pending is cleared first: a boot whose dell-boot-ok has not finished yet
# would otherwise send GRUB to the previous generation.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
dtb=$1
O=(-o ControlPath=none -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o BatchMode=yes)
ip=$(tools/dell-ip.sh)
scp -q "${O[@]}" "$dtb" "root@$ip:/tmp/variant.dtb"
ssh "${O[@]}" "root@$ip" 'set -e; if [ -d /boot/EFI/dell-linux ]; then b=/boot; else mkdir -p /mnt/ssdboot; mountpoint -q /mnt/ssdboot || mount /dev/disk/by-label/DELLBOOT /mnt/ssdboot; b=/mnt/ssdboot; fi
  cd $b/EFI/dell-linux; cp current.dtb current-good.dtb; cp /tmp/variant.dtb current.dtb; sed -i "s/^pending=1$/pending=0/" grubenv; sync; cmp -s current.dtb /tmp/variant.dtb && echo "variant installed ($b)"; cd /; [ $b = /mnt/ssdboot ] && umount /mnt/ssdboot; true' || exit 1
tools/boot-ssd-once.sh "$ip" >/dev/null
tools/dell-reboot.sh ssd 900 >/dev/null || echo "reboot helper: no ssd node seen"
ip=$(tools/dell-ip.sh)
ssh "${O[@]}" "root@$ip" '
  echo "dt: $(grep -o "dell.dt=[a-z-]*" /proc/cmdline) uptime $(cut -d" " -f1 /proc/uptime) system $(grep -o "init=[^ ]*" /proc/cmdline | cut -c22-31) ecam-node: $(ls /sys/firmware/devicetree/base | grep -c pcie-ecam)"
  if grep -q dell.dt=ssd /proc/cmdline; then
    dmesg | grep -iE "pci-host-generic|pcie-ecam|nvme|0002:" | head -20
    for d in /sys/bus/pci/devices/0002:*; do echo "$d $(cat $d/vendor):$(cat $d/device) width $(cat $d/current_link_width 2>/dev/null)/$(cat $d/max_link_width 2>/dev/null) speed $(cat $d/current_link_speed 2>/dev/null)"; done
    cat /proc/interrupts | grep -i -E "nvme|pci" | head -4
    dev=$(ls /dev/nvme0n1 2>/dev/null) && dd if=$dev of=/dev/null bs=4M count=1024 iflag=direct 2>&1 | tail -1
  fi
  if mountpoint -q /boot && [ -d /boot/EFI/dell-linux ]; then b=/boot; else mkdir -p /mnt/ssdboot; mount /dev/disk/by-label/DELLBOOT /mnt/ssdboot; b=/mnt/ssdboot; fi
  cd $b/EFI/dell-linux && cp current-good.dtb current.dtb && sed -i "s/^pending=1$/pending=0/" grubenv && sync && echo "restored current.dtb (from $b)"
  cd /; [ "$b" = /mnt/ssdboot ] && umount /mnt/ssdboot; true'
