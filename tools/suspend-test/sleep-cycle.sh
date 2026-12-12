#!/run/current-system/sw/bin/bash
# sleep-cycle.sh N SECS [MODE]: N suspend cycles through systemd with an RTC
# wake after SECS. MODE=wdt (default) keeps the hardware watchdog running
# through sleep (SECS must stay < ~28: a hang then resets the machine).
# MODE=nowdt: unprotected (needs a reliable RTC wake). Log: /var/log/dell-sleep.log
export PATH=/run/current-system/sw/bin
n=${1:-1}; secs=${2:-15}; mode=${3:-wdt}
log=/var/log/dell-sleep.log
say(){ echo "$(date -Is) $*" >> $log; sync; }
# seconds spent suspended since boot: CLOCK_BOOTTIME - CLOCK_MONOTONIC
slept_total(){ awk -v b=$(cut -d' ' -f1 /proc/uptime) '/^now at/{print b - $3/1e9; exit}' /proc/timer_list; }
rearm(){ busctl set-property org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager RuntimeWatchdogUSec t $1; }
p=/sys/module/qcom_wdt/parameters/keep_running_in_suspend
# Whatever ends this script, the watchdog must not stay armed for sleep: a
# later lid-close suspend would be reset by it after 20 s (it happened on
# 2026-12-12, when the final write below failed).
unkeep(){ echo N > $p; [ "$(cat $p)" = N ] || { sleep 2; echo N > $p; }
  [ "$(cat $p)" = N ] || say "WARNING: keep_running_in_suspend is still $(cat $p)"; }
trap unkeep EXIT
[ $mode = wdt ] && echo Y > $p || echo N > $p
echo 1 > /sys/power/pm_print_times
echo 1 > /sys/power/pm_debug_messages
say "=== start via=${VIA:-direct} n=$n secs=$secs mode=$mode wdt-keep=$(cat $p) $(uname -r) $(readlink /run/current-system | cut -c12-19)"
/root/sleep-health.sh | sed 's/^/  pre: /' >> $log
for i in $(seq 1 $n); do
  dmesg -C
  e0=$(cat /sys/class/power_supply/qcom-battmgr-bat/energy_now)
  rtcwake -m no -s $secs >/dev/null
  [ $mode = wdt ] && rearm 32000000
  t0=$(date +%s.%N)
  if [ "${VIA:-}" = logind ]; then
    # The real path (lid, GNOME, systemctl suspend): logind sends
    # PrepareForSleep to NetworkManager, GNOME etc. Returns at once, so wait
    # until CLOCK_BOOTTIME - CLOCK_MONOTONIC grows (we slept) and settle.
    d0=$(slept_total)
    systemctl suspend; rc=$?
    for w in $(seq 1 $((secs + 60))); do
      sleep 1
      d1=$(slept_total)
      [ $(awk "BEGIN{print ($d1 - $d0) > 3}") = 1 ] && break
    done
  else
    systemctl start systemd-suspend.service; rc=$?
  fi
  t1=$(date +%s.%N)
  rearm 20000000
  say "cycle $i: rc=$rc wall $(awk "BEGIN{printf \"%.1f\", $t1 - $t0}") s"
  sleep 20
  dmesg > /var/log/dell-sleep-dmesg-$i.txt
  /root/sleep-health.sh | sed "s/^/  post$i: /" >> $log
  dmesg | grep -E "PM: suspend (entry|exit)|resume of devices complete|suspend of devices complete|Triggering wakeup|wakeup from|Freezing|Filesystems sync" | sed 's/^/    /' >> $log
  dmesg | grep -E "returned [^0]|returned 0 after [0-9]{6,} usecs|error|fail|timed out|timeout|WARNING" | grep -v "returned 0 after [0-9]\{1,5\} usecs" | head -30 | sed 's/^/    ! /' >> $log
  sleep 5
done
unkeep
echo 0 > /sys/power/pm_debug_messages
say "=== done"
