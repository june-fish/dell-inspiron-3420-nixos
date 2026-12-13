#!/usr/bin/env bash
# battery-session.sh : wait until the Dell runs on battery with nobody logged
# in (and between 09:00 and 01:00), then measure what is still unmeasured:
#   1. idle baseline on the installed tree (ASPM, USB PM, TEO + core idle)
#   2. the installed tree with the eight working interconnect providers
#   3. the installed tree with cpuidle.off=1 (core idle states unused)
# Each variant boots once through with-dtb.sh (pmeasure.sh, 90 s, backlight
# 0) and is restored. Results go to logs/battery-session-<date>.txt. Stops if
# the laptop goes back on the charger or someone logs in.
# DELL_USER: the desktop user whose login session counts as "someone".
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
: "${DELL_USER:?set DELL_USER to the desktop user on the laptop}"
O=(-o ControlPath=none -o ControlMaster=no -o ConnectTimeout=15 -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
mkdir -p logs
log=logs/battery-session-$(date +%F).txt
r() { ssh "${O[@]}" "root@$(tools/dell-ip.sh)" "$@"; }
ready() {
  local h; h=$(date +%H); { [ "$h" -ge 9 ] || [ "$h" -lt 1 ]; } || return 1
  r 'grep -q Discharging /sys/class/power_supply/qcom-battmgr-bat/status && ! loginctl list-sessions --no-legend | grep -q " '"$DELL_USER"' " && grep -q dell.dt=ssd /proc/cmdline' 2>/dev/null
}
echo "$(date -Is) waiting for battery + nobody logged in" >> "$log"
until ready; do sleep 120; done
echo "$(date -Is) start, capacity $(r 'cat /sys/class/power_supply/qcom-battmgr-bat/capacity')%" >> "$log"
scp -q "${O[@]}" tools/power-test/pmeasure.sh "root@$(tools/dell-ip.sh):/root/pmeasure.sh"
r 'bl=$(cat /sys/class/backlight/backlight/brightness); echo 0 > /sys/class/backlight/backlight/brightness; sleep 30; bash /root/pmeasure.sh 120 baseline-installed; echo $bl > /sys/class/backlight/backlight/brightness' >> "$log" 2>&1
ready || { echo "$(date -Is) stopped (charger or user)" >> "$log"; exit 0; }
cur=$(mktemp -d); r 'cat /boot/EFI/dell-linux/current.dtb' > "$cur/cur.dtb"; cp "$cur/cur.dtb" "$cur/icc8.dtb"; chmod u+w "$cur/icc8.dtb"
nix shell nixpkgs#dtc -c sh -c "for n in /interconnect-mc-virt /interconnect-camnoc-virt /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter; do fdtput -t s $cur/icc8.dtb \$n status okay; done"
tools/power-test/with-dtb.sh "$cur/icc8.dtb" interconnect-8 >> "$log" 2>&1
ready || { echo "$(date -Is) stopped (charger or user)" >> "$log"; exit 0; }
{
  tools/power-test/with-dtb.sh "$cur/cur.dtb" core-idle-off 's/ cpuidle.governor=teo/ cpuidle.off=1/'
  tools/power-test/with-dtb.sh "$cur/cur.dtb" baseline-again
  echo "$(date -Is) done"
} >> "$log" 2>&1
rm -rf "$cur"
