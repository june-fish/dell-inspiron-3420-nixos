#!/bin/sh
# rail-ab.sh [LOWEST_LEVEL] : run ON the laptop as root, ON BATTERY, detached:
#   systemd-run --unit=rail-ab --collect /run/current-system/sw/bin/sh /root/rail-ab.sh 256
# and read /var/log/dell-rail-ab.log afterwards (about 2 min per level).
#
# Needs the kernel with rpmhpd.unsynced_level (linux branch power-opt-7.4). Linux
# holds CX and MX at their top corner (TURBO_L1) for the whole uptime because
# pd_ignore_unused keeps rpmhpd unsynced. This steps that clamp down, one
# level at a time, down to LOWEST_LEVEL (default 256 = NOM; then 192 = SVS_L1,
# 128 = SVS, 64 = LOW_SVS on later runs), and at each level records
#   - the PMIC switcher setpoints (which rail moved, and to what voltage),
#   - the battery draw (60 s average, backlight as found),
#   - a health check: cold read of ~200 MB from the NVMe, ping of the
#     gateway over Wi-Fi, new kernel errors.
# It stops at the first level with a failed check and always restores the
# default clamp. If a level hangs the machine, the hardware watchdog resets
# it and the next boot is back on the default (nothing is persistent).
export PATH=/run/current-system/sw/bin
P=/sys/module/rpmhpd/parameters/unsynced_level
B=/sys/class/power_supply/qcom-battmgr-bat
LOW=${1:-256}; log=/var/log/dell-rail-ab.log
here=$(dirname "$0")
[ -e $P ] || { echo "no $P: this kernel lacks the rpmhpd.unsynced_level patch" >> $log; exit 1; }
measure() { # SECONDS -> average W
  n=0; s=0; end=$(( $(date +%s) + $1 ))
  while [ $(date +%s) -lt $end ]; do p=$(cat $B/power_now); s=$((s + ${p#-})); n=$((n+1)); sleep 1; done
  echo "$s $n" | awk '{printf "%.2f", $1/$2/1e6}'
}
health() {
  e0=$(dmesg | grep -c -i -E 'nvme.*(timeout|error|reset)|AER|ath11k.*(fail|error|crash)|xhci.*(died|error)|SError|rcu.*stall')
  echo 3 > /proc/sys/vm/drop_caches
  f=$(find /nix/store -maxdepth 2 -type f -size +40M 2>/dev/null | head -5)
  [ -n "$f" ] && { cat $f > /dev/null || return 1; }
  gw=$(ip route | awk '/^default/{print $3; exit}')
  [ -n "$gw" ] && { ping -c 3 -W 2 $gw > /dev/null || return 1; }
  e1=$(dmesg | grep -c -i -E 'nvme.*(timeout|error|reset)|AER|ath11k.*(fail|error|crash)|xhci.*(died|error)|SError|rcu.*stall')
  [ "$e1" = "$e0" ]
}
orig=$(cat $P)
{
echo "== $(date -Is) kernel $(uname -r) bat $(cat $B/status) $(cat $B/capacity)% bl $(cat /sys/class/backlight/backlight/brightness) lowest level $LOW"
grep -q Discharging $B/status || echo "NOT on battery: the power column will read 0"
sleep 30
echo "level default($orig): rails $(sh $here/pmic-rails.sh smps)"
echo "level default($orig): $(measure 60) W"
for lvl in 416 384 256 192 128 64; do
  [ $lvl -ge $LOW ] || break
  echo $lvl > $P; sync; sleep 15
  echo "level $lvl: rails $(sh $here/pmic-rails.sh smps)"
  if health; then echo "level $lvl: health ok"; else echo "level $lvl: HEALTH CHECK FAILED, stopping"; break; fi
  echo "level $lvl: $(measure 60) W"
done
echo $orig > $P; sleep 15
echo "restored($(cat $P)): rails $(sh $here/pmic-rails.sh smps)"
echo "restored: $(measure 60) W"
dmesg | grep -i 'unsynced clamp' | tail -20
echo "== $(date -Is) done"
} >> $log 2>&1
