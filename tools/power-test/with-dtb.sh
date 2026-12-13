#!/usr/bin/env bash
# with-dtb.sh DTB LABEL [SED] : boot the SSD system once with DTB as
# current.dtb and, if given, SED applied to the GRUB config (e.g. to drop a
# kernel parameter), only inside the `current` menu entry so GRUB's
# `previous` fallback stays a known-good boot; both are restored right after
# the boot. The SSD system's network deadman (dell-deadman.service, armed by
# the `deadman` marker on DELLBOOT) resets a variant that boots without
# network after about 7 minutes, so a dead network cannot strand the machine
# (the OSI cluster-idle tree did exactly that on 2026-10-16). Then measure
# idle battery power with the backlight at 0 (pmeasure.sh, 90 s). On battery.
# A boot that hangs falls back through GRUB's pending flag to the previous
# generation (good tree and kernel).
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
dtb=$1 label=$2 sedexpr=${3:-}
O=(-o ControlPath=none -o ControlMaster=no -o ConnectTimeout=15 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o BatchMode=yes)
ip=$(tools/dell-ip.sh)
scp -q "${O[@]}" "$dtb" "root@$ip:/tmp/variant.dtb" || exit 1
scp -q "${O[@]}" tools/power-test/pmeasure.sh "root@$ip:/root/pmeasure.sh" || exit 1
ssh "${O[@]}" "root@$ip" 'set -e; cd /boot/EFI/dell-linux; cp current.dtb current-good.dtb; cp grub.cfg grub-good.cfg; cp /tmp/variant.dtb current.dtb; touch deadman; [ -n "'"$sedexpr"'" ] && sed -i "/--id current/,/^}/{'"$sedexpr"'}" grub.cfg; sed -i "s/^pending=1$/pending=0/" grubenv; sync; echo "variant installed"' || exit 1
tools/boot-ssd-once.sh "$ip" >/dev/null 2>&1
tools/dell-reboot.sh ssd 900 >/dev/null || echo "reboot helper: no ssd node seen"
ip=$(tools/dell-ip.sh)
ssh "${O[@]}" "root@$ip" 'cd /boot/EFI/dell-linux && cp current-good.dtb current.dtb && cp grub-good.cfg grub.cfg && rm -f deadman && sync && echo "restored current.dtb and grub.cfg"'
ssh "${O[@]}" "root@$ip" "
  echo \"running: \$(grep -o 'init=[^ ]*' /proc/cmdline | cut -c22-31), variant tree: \$(cmp -s /sys/firmware/fdt /tmp/variant.dtb && echo yes || echo no), cpuidle: \$(cat /sys/devices/system/cpu/cpuidle/current_driver 2>/dev/null || echo none)\"
  timeout 150 systemctl is-system-running --wait >/dev/null; sleep 60
  bl0=\$(cat /sys/class/backlight/backlight/brightness)
  echo 0 > /sys/class/backlight/backlight/brightness
  bash /root/pmeasure.sh 90 '$label'
  echo \$bl0 > /sys/class/backlight/backlight/brightness
  echo \"icc providers bound: \$(ls /sys/bus/platform/drivers/ | grep -c -i -E 'qnoc|icc|interconnect') bcm: \$(ls /sys/bus/platform/devices | grep -c bcm)\"
  dmesg | grep -i -E 'icc|interconnect|bcm|qcom_icc' | grep -i -E 'error|fail|timeout' | head -5"
