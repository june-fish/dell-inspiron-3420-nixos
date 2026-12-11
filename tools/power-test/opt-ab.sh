#!/bin/sh
# opt-ab.sh [SECONDS] : run ON the laptop as root, ON BATTERY, detached, and
# stay logged out until it is done (about 12 windows of SECONDS, default 200):
#   systemd-run --unit=opt-ab --collect /run/current-system/sw/bin/sh /root/opt-ab.sh
# Log: /var/log/dell-opt-ab.log
#
# Runtime A/B of the power-opt knobs on a kernel/tree that has them:
#   1. USB PHY runtime PM: power/control auto (PHYs suspend under idle
#      controllers) against on, alternating, system idle.
#   2. schedutil rate limit 10 ms against 1 ms under a synthetic light load
#      (one task waking 40 times a second for a few ms of work), alternating.
# Everything is put back the way it was found.
export PATH=/run/current-system/sw/bin
B=/sys/class/power_supply/qcom-battmgr-bat; L=/var/log/dell-opt-ab.log
S=${1:-200}
PHYS="88e2000 88e3000 88e4000 88e5000 88e8000 88ed000"
say() { echo "$(date +%T) $*" >> $L; sync $L; }
avg() { n=0; s=0; end=$(( $(date +%s) + $1 )); while [ $(date +%s) -lt $end ]; do p=$(cat $B/power_now); s=$((s + ${p#-})); n=$((n+1)); sleep 5; done; echo "$s $n" | awk '{printf "%.3f", $1/$2/1e6}'; }
phy() { for p in $PHYS; do echo $1 > /sys/devices/platform/soc/$p.phy/power/control; done; }
phystat() { for p in $PHYS; do printf '%s ' "$(cat /sys/devices/platform/soc/$p.phy/power/runtime_status)"; done; }
rl() { for f in /sys/devices/system/cpu/cpufreq/policy*/schedutil/rate_limit_us; do echo $1 > $f; done; }
rl0=$(cat /sys/devices/system/cpu/cpufreq/policy0/schedutil/rate_limit_us)
k0=$(dmesg -l emerg,alert,crit,err,warn | wc -l)
say "== $(date -Is) kernel $(uname -r) gen $(readlink /run/current-system | cut -c12-19) bat $(cat $B/status) $(cat $B/capacity)% bl $(cat /sys/class/backlight/backlight/brightness) rate_limit $rl0 window ${S}s energy_now $(cat $B/energy_now)"
sleep 60
for m in auto on auto on auto; do
  phy $m; sleep 20
  st=$(phystat)
  say "idle, phy $m [$st]: $(avg $S) W load $(cut -d' ' -f1 /proc/loadavg)"
done
phy auto
# light load: bash wakes every 25 ms and spins for a few ms
mkfifo /tmp/opt-ab.fifo 2>/dev/null
bash -c 'exec 3<>/tmp/opt-ab.fifo; while :; do read -t 0.025 -u 3 x; for i in {1..3000}; do :; done; done' &
lp=$!
for r in 10000 1000 10000 1000; do
  rl $r; sleep 15
  a=$(head -1 /proc/stat)
  w=$(avg $S)
  b=$(head -1 /proc/stat)
  busy=$(echo "$a $b" | awk '{t1=0; for(i=2;i<=9;i++) t1+=$i; t2=0; for(i=13;i<=20;i++) t2+=$i; printf "%.1f", 100*(1-($16-$5)/(t2-t1))}')
  say "light load, rate_limit $r: $w W cpu busy ${busy}%"
done
kill $lp; rm -f /tmp/opt-ab.fifo
rl $rl0
sleep 20
say "idle again, phy auto [$(phystat)]: $(avg $S) W load $(cut -d' ' -f1 /proc/loadavg)"
k1=$(dmesg -l emerg,alert,crit,err,warn | wc -l)
say "new kernel warnings during the run: $((k1 - k0))"
[ $k1 = $k0 ] || dmesg -l emerg,alert,crit,err,warn | tail -n $((k1 - k0)) >> $L
say "== done energy_now $(cat $B/energy_now) $(cat $B/capacity)%"
