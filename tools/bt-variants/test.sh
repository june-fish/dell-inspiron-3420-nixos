#!/usr/bin/env bash
# test.sh VARIANT.dtb : boot it once on the SSD system as current.dtb, report
# Bluetooth state, then put the known-good tree back.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
dtb=$1
O=(-o ControlPath=none -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o BatchMode=yes)
ip=$(tools/dell-ip.sh)
scp -q "${O[@]}" "$dtb" "root@$ip:/tmp/variant.dtb"
ssh "${O[@]}" "root@$ip" 'set -e; if [ -d /boot/EFI/dell-linux ]; then b=/boot; else mkdir -p /mnt/ssdboot; mountpoint -q /mnt/ssdboot || mount /dev/disk/by-label/DELLBOOT /mnt/ssdboot; b=/mnt/ssdboot; fi
  cd $b/EFI/dell-linux; [ -e current-good.dtb ] || cp current.dtb current-good.dtb; cp /tmp/variant.dtb current.dtb; sync; cmp -s current.dtb /tmp/variant.dtb && echo "variant installed ($b)"; cd /; [ $b = /mnt/ssdboot ] && umount /mnt/ssdboot; true' || exit 1
tools/boot-ssd-once.sh "$ip" >/dev/null
tools/dell-reboot.sh ssd 900 >/dev/null || echo "reboot helper: no ssd node seen"
ip=$(tools/dell-ip.sh)
ssh "${O[@]}" "root@$ip" '
  echo "dt: $(grep -o "dell.dt=[a-z-]*" /proc/cmdline) uptime $(cut -d" " -f1 /proc/uptime)"
  for n in ldo7 ldo9; do printf "%s " "$(cat /proc/device-tree/soc/rsc@18200000/regulators-0/$n/regulator-name 2>/dev/null)"; done
  for n in smps5; do printf "%s " "$(cat /proc/device-tree/soc/rsc@18200000/regulators-0/$n/regulator-name 2>/dev/null)"; done
  for n in ldo11 smps6 smps7; do printf "%s " "$(cat /proc/device-tree/soc/rsc@18200000/regulators-1/$n/regulator-name 2>/dev/null)"; done; echo
  for r in /sys/class/regulator/regulator.*; do case "$(cat $r/name)" in bt-*) echo "  $(cat $r/name) $(cat $r/state 2>/dev/null) $(cat $r/microvolts 2>/dev/null)";; esac; done
  sleep 20; dmesg | grep -iE "bluetooth: hci0|qca|pwrseq" | tail -6; ls /sys/class/bluetooth 2>/dev/null
  grep -E "gpio(43|46|169|170) " /sys/kernel/debug/gpio
  if mountpoint -q /boot && [ -d /boot/EFI/dell-linux ]; then b=/boot; else mkdir -p /mnt/ssdboot; mount /dev/disk/by-label/DELLBOOT /mnt/ssdboot; b=/mnt/ssdboot; fi
  cd $b/EFI/dell-linux && cp current-good.dtb current.dtb && sed -i "s/^pending=1$/pending=0/" grubenv && sync && echo "restored current.dtb (from $b)"
  cd /; [ "$b" = /mnt/ssdboot ] && umount /mnt/ssdboot; true'
