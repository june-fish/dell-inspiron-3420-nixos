#!/run/current-system/sw/bin/bash
# drain.sh SECS [TAG]: measure battery drain in s2idle (on battery only).
# The gauge reports whole percents (energy_now = percent x energy_full), so:
# wait for a percent tick, suspend right away for SECS (RTC wake), and after
# resume integrate power_now until the next tick. Sleep energy = the energy
# between the two ticks minus the integrated awake parts; sleep time from
# CLOCK_BOOTTIME - CLOCK_MONOTONIC.
# The gauge value is stale for a few seconds after a resume: a change in the
# first SETTLE seconds is the gauge catching up, not a tick, so the reading
# after SETTLE is taken as the level at resume and the next change after it
# as tick B. (The first version took the catch-up for tick B; its result was
# only a lower bound.)
# Environment: ATTICK=1 starts at once (the caller knows a tick just
# happened, as at the end of a previous run); WD=none leaves the watchdog
# off in sleep (default: with the qcom_wdt suspend_pet_s kernel the hardware
# watchdog guards the whole sleep, budget SECS + 120 s, at the cost of one
# core wake every bark); FLOOR=N refuses below N percent (default 12).
export PATH=/run/current-system/sw/bin
secs=${1:?secs}; tag=${2:-}
log=/var/log/dell-drain.log
b=/sys/class/power_supply/qcom-battmgr-bat
say(){ echo "$(date -Is) $*" >> $log; sync; }
mono(){ awk '/^now at/{print $3/1e9; exit}' /proc/timer_list; }
boot(){ cut -d' ' -f1 /proc/uptime; }
rearm(){ busctl set-property org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager RuntimeWatchdogUSec t $1; }
[ "$(cat $b/status)" = Discharging ] || { say "not discharging, refusing"; exit 1; }
[ "$(cat $b/capacity)" -ge "${FLOOR:-12}" ] || { say "battery at $(cat $b/capacity)%, below the floor, refusing"; exit 1; }
settle=${SETTLE:-20}
p=/sys/module/qcom_wdt/parameters
# Never leave the watchdog armed for sleep (see sleep-cycle.sh).
unkeep(){ echo N > $p/keep_running_in_suspend; [ -w $p/suspend_pet_s ] && echo 0 > $p/suspend_pet_s
  [ "$(cat $p/keep_running_in_suspend)" = N ] || say "WARNING: keep_running_in_suspend is still set"; }
trap unkeep EXIT
if [ "${WD:-}" = none ]; then echo N > $p/keep_running_in_suspend; wd=none
elif [ -w $p/suspend_pet_s ]; then
  echo Y > $p/keep_running_in_suspend; echo $((secs + 120)) > $p/suspend_pet_s; wd=pet
elif [ $secs -le 25 ]; then echo Y > $p/keep_running_in_suspend; wd=keep
else echo N > $p/keep_running_in_suspend; wd=none; fi
say "=== drain secs=$secs wd=$wd tag=$tag ec_notify=$(cat /sys/module/dell_inspiron_3420_ec/parameters/standby_notify 2>/dev/null) sleep_release=$(cat /sys/module/rpmhpd/parameters/sleep_release 2>/dev/null) sleepset=$(cat /sys/module/rpmh_sleepset/parameters/votes 2>/dev/null) keep_on='$(cat /sys/module/core/parameters/sleep_keep_on)' $(uname -r) $(readlink /run/current-system | cut -c12-19) bl=$(cat /sys/class/backlight/*/brightness)"
# Phase A: wait for a tick.
c0=$(cat $b/capacity); n=0
[ -n "${ATTICK:-}" ] || while [ "$(cat $b/capacity)" = "$c0" ]; do sleep 1; n=$((n+1)); [ $n -gt 1500 ] && { say "no tick in 25 min"; exit 1; }; done
ea=$(cat $b/energy_now); ca=$(cat $b/capacity); pa=$(cat $b/power_now)
say "tick A: cap $c0 -> $ca e=$ea p=$pa"
cp /proc/interrupts /run/drain-irq-before
m0=$(mono); b0=$(boot)
rtcwake -m no -s $secs >/dev/null
rearm 32000000
systemctl start systemd-suspend.service; rc=$?
rearm 20000000
m1=$(mono); b1=$(boot)
cp /proc/interrupts /run/drain-irq-after
slept=$(awk "BEGIN{print ($b1-$b0)-($m1-$m0)}")
awake0=$(awk "BEGIN{print $m1-$m0}")
say "back rc=$rc: slept $slept s, awake around the sleep $awake0 s, p=$(cat $b/power_now)"
# Phase B: integrate power until the next tick. power_now is stale after a
# resume as well: until it changes, use the pre-sleep value.
t=$(mono); e_awake=$(awk "BEGIN{print -($pa)/1e6*$awake0/3600}")   # Wh, entry+exit at the pre-sleep power
p_stale=$(cat $b/power_now); cr=
while :; do
  sleep 1
  pw=$(cat $b/power_now); now=$(mono)
  [ "$pw" = "$p_stale" ] && pw=$pa || p_stale=
  e_awake=$(awk "BEGIN{print $e_awake + (-($pw)/1e6)*($now-$t)/3600}"); t=$now
  cb=$(cat $b/capacity)
  if [ -z "$cr" ]; then
    [ $(awk "BEGIN{print ($t-$m1)>=$settle}") = 1 ] && { cr=$cb; er=$(cat $b/energy_now); say "level at resume: cap $cr e=$er (after ${settle} s)"; }
    continue
  fi
  [ "$cb" != "$cr" ] && break
  [ $(awk "BEGIN{print ($t-$m1)>3600}") = 1 ] && { say "no tick in 1 h after resume"; exit 1; }
done
eb=$(cat $b/energy_now)
say "tick B: cap $cr -> $cb e=$eb, awake after resume $(awk "BEGIN{print $t-$m1}") s, awake energy $e_awake Wh"
awk -v ea=$ea -v eb=$eb -v er=$er -v u=$(( $(cat $b/energy_full) / 100 )) -v aw=$e_awake -v s=$slept -v tag="$tag" 'BEGIN{tot=(ea-eb)/1e6; sl=tot-aw; lo=(ea-er)/1e6; hi=lo+u/1e6
  printf "RESULT %s: between ticks %.3f Wh, awake %.3f Wh, asleep %.3f Wh over %.0f s = %.3f W (from the level at resume alone: %.2f to %.2f W)\n", tag, tot, aw, sl, s, sl/(s/3600), lo/(s/3600), hi/(s/3600)}' >> $log
echo "irq counts during the sleep (top):" >> $log
paste <(awk '{s=0; for(i=2;i<=9;i++) s+=$i; print $1, s}' /run/drain-irq-before) <(awk '{s=0; for(i=2;i<=9;i++) s+=$i; print s, $NF, $(NF-1)}' /run/drain-irq-after) | awk '$1==$1 && $3-$2>0 {print $3-$2, $1, $5, $4}' | sort -rn | head -15 >> $log
dmesg | grep -E "Triggering wakeup|petted|PM: suspend (entry|exit)" | tail -6 >> $log
unkeep
say "=== done"
