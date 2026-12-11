#!/bin/sh
# rail-step.sh [LOWEST_LEVEL] [SECONDS_PER_LEVEL] [START_LEVEL]
# Run ON the laptop as root, ON BATTERY, detached, and stay logged out:
#   systemd-run --unit=rail-step --collect /run/current-system/sw/bin/sh /root/rail-step.sh 256 180
# Log: /var/log/dell-rail-step.log (synced after every line, so a reset
# shows the level it happened at).
#
# Steps rpmhpd.unsynced_level (the clamp Linux puts on CX/MX while rpmhpd is
# unsynced, see rail-ab.sh) down from the default, one level at a time, to
# LOWEST_LEVEL (416 TURBO_L1, 384 TURBO, 256 NOM, 192 SVS_L1, 128 SVS,
# 64 LOW_SVS). START_LEVEL skips the levels above it. At each level:
#   - PMIC switcher setpoints (which rail moved),
#   - health: cold 200 MB NVMe read, gateway ping over Wi-Fi, battery gauge
#     answers (ADSP alive), DRM connector still readable,
#   - battery draw averaged over SECONDS_PER_LEVEL, while watching dmesg.
# ANY new kernel message of level warning or worse (RPMh, display, ADSP,
# GPU, NVMe, USB, ...) or a failed check restores the default at once and
# ends the run. A hang resets through the watchdog; nothing is persistent.
export PATH=/run/current-system/sw/bin
P=/sys/module/rpmhpd/parameters/unsynced_level
B=/sys/class/power_supply/qcom-battmgr-bat
LOW=${1:-256}; SECS=${2:-180}; START=${3:-416}; log=/var/log/dell-rail-step.log
here=$(dirname "$0")
say() { echo "$(date +%T) $*" >> $log; sync $log; }
[ -e $P ] || { say "no $P: this kernel lacks the rpmhpd.unsynced_level patch"; exit 1; }
orig=$(cat $P)
kcount() { dmesg -l emerg,alert,crit,err,warn | wc -l; }
knew() { dmesg -l emerg,alert,crit,err,warn | tail -n +$(( $1 + 1 )); }
restore() { echo $orig > $P; say "restored default ($(cat $P)): rails $(sh $here/pmic-rails.sh smps)"; }
# measure SECONDS BASELINE_COUNT -> "W.WW" on stdout, non-zero on new kernel messages
measure() {
  n=0; s=0; end=$(( $(date +%s) + $1 ))
  while [ $(date +%s) -lt $end ]; do
    p=$(cat $B/power_now) || return 1
    s=$((s + ${p#-})); n=$((n+1))
    [ $((n % 5)) = 0 ] && [ "$(kcount)" != "$2" ] && return 1
    sleep 2
  done
  echo "$s $n" | awk '{printf "%.2f", $1/$2/1e6}'
}
health() {
  echo 3 > /proc/sys/vm/drop_caches
  f=$(find /nix/store -maxdepth 2 -type f -size +40M 2>/dev/null | head -5)
  [ -n "$f" ] && { cat $f > /dev/null || { say "  NVMe read failed"; return 1; }; }
  gw=$(ip route | awk '/^default/{print $3; exit}')
  [ -n "$gw" ] && { ping -c 3 -W 2 $gw > /dev/null || { say "  gateway ping failed"; return 1; }; }
  cat $B/voltage_now > /dev/null || { say "  battery gauge (ADSP) read failed"; return 1; }
  cat /sys/class/drm/card*-eDP-1/status > /dev/null || { say "  eDP connector read failed"; return 1; }
  return 0
}
say "== $(date -Is) kernel $(uname -r) bat $(cat $B/status) $(cat $B/capacity)% bl $(cat /sys/class/backlight/backlight/brightness) lowest $LOW, ${SECS}s per level, sessions: $(loginctl list-sessions --no-legend | awk '{print $3}' | sort | uniq -c | tr -s ' \n' ' ')"
grep -q Discharging $B/status || say "NOT on battery: the power column will read 0"
sleep 30
k0=$(kcount)
say "default($orig): rails $(sh $here/pmic-rails.sh smps)"
w=$(measure $SECS $k0) || { say "kernel messages during the baseline, not starting:"; knew $k0 >> $log; exit 1; }
say "default($orig): $w W (load $(cut -d' ' -f1-3 /proc/loadavg))"
ok=1
for lvl in 416 384 256 192 128 64; do
  [ $lvl -le $START ] || continue
  [ $lvl -ge $LOW ] || break
  say "level $lvl: setting"
  echo $lvl > $P
  sleep 10
  say "level $lvl: rails $(sh $here/pmic-rails.sh smps)"
  if ! health; then say "level $lvl: HEALTH CHECK FAILED"; ok=0; break; fi
  if [ "$(kcount)" != "$k0" ]; then say "level $lvl: NEW KERNEL MESSAGES"; ok=0; break; fi
  say "level $lvl: health ok"
  if ! w=$(measure $SECS $k0); then say "level $lvl: NEW KERNEL MESSAGES or gauge failure while measuring"; ok=0; break; fi
  say "level $lvl: $w W (load $(cut -d' ' -f1-3 /proc/loadavg))"
done
restore
[ $ok = 1 ] || { say "stopped early; new kernel messages:"; knew $k0 >> $log; sync $log; }
sleep 15
w=$(measure $SECS $(kcount)) && say "default again: $w W (load $(cut -d' ' -f1-3 /proc/loadavg))"
dmesg | grep -i 'unsynced clamp' | tail -24 >> $log
say "== done (ok=$ok)"
