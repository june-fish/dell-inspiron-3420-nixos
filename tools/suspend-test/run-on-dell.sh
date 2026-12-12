#!/usr/bin/env bash
# run-on-dell.sh [STAGE...] : staged s2idle test, run ON the laptop (via
# systemd-run). Stages: freezer devices platform (pm_test levels), s2idle
# (a real sleep with a 5 s RTC wake). Default: all of them in that order.
# The watchdog keeps counting through suspend (qcom_wdt
# keep_running_in_suspend), so a stage that hangs resets the machine within
# ~20 s; the log on disk then ends at the stage that hung.
log=/var/log/dell-suspend-test.log
# Re-arm systemd's hardware watchdog with a fresh, longer budget right before
# each sleep (setting the property pets it): with the default 20 s and pings
# every 10 s, a normal 10-15 s test cycle could itself trip the watchdog.
rearm(){ busctl set-property org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager RuntimeWatchdogUSec t "$1"; }
usb_buses(){ local n=0 d; for d in /sys/bus/usb/devices/usb*; do [ -e "$d" ] && n=$((n+1)); done; echo "$n"; }
say(){ echo "$(date -Is) $*" >> $log; [ -w /dev/pmsg0 ] && echo "suspend-test: $*" > /dev/pmsg0; sync; }
p=/sys/module/qcom_wdt/parameters/keep_running_in_suspend
[ -w $p ] || { say "no $p: kernel without the watchdog patch, refusing"; exit 1; }
echo Y > $p
echo 1 > /sys/power/pm_debug_messages 2>/dev/null
# Keep the console (and with it the pstore console in RAM) printing through
# suspend, with one line per device callback: after a watchdog reset,
# /sys/fs/pstore/console-ramoops-0 shows the last callback that ran.
echo N > /sys/module/printk/parameters/console_suspend
echo 1 > /sys/power/pm_print_times
echo 8 > /proc/sys/kernel/printk
kp=
for f in /sys/module/*/parameters/sleep_keep_on; do
  if [ -e "$f" ]; then kp=$f; break; fi
done
[ -n "$kp" ] && echo "${KEEP:-}" > "$kp"
say "start: genpd sleep_keep_on=${KEEP:-(device-less only)} ($kp), $(cat /sys/power/mem_sleep), kernel $(uname -r), wdt keep=$(cat $p)"
stages=${*:-freezer devices platform s2idle}
# DPOFF=1: force connected DP outputs off first (an active DP alt-mode link
# hangs the noirq phase), detect them again at the end.
forced=""
if [ "${DPOFF:-}" = 1 ]; then
  for c in /sys/class/drm/card*-DP-*; do
    [ "$(cat "$c/status")" = connected ] && echo off > "$c/status" && forced="$forced $c"
  done
  [ -n "$forced" ] && sleep 3
  say "DP forced off:${forced:- none}"
fi
for stage in $stages; do
  [ "$stage" = s2idle ] && continue
  echo "$stage" > /sys/power/pm_test
  say "stage $stage: suspending"
  dmesg -C
  rearm 30000000
  if echo freeze > /sys/power/state; then rc=0; else rc=1; fi
  rearm 20000000
  say "stage $stage: back rc=$rc"; dmesg >> $log
  grep -E "^[a-z]" /sys/kernel/debug/pm_genpd/pm_genpd_summary | head -24 >> $log; sync
done
echo none > /sys/power/pm_test
case " $stages " in *" s2idle "*) n=3;; *) n=0;; esac
for i in $(seq 1 "$n"); do
  say "s2idle $i: rtcwake in 5 s"
  dmesg -C
  rtcwake -m no -s 5 >/dev/null
  rearm 30000000
  if echo freeze > /sys/power/state; then rc=0; else rc=1; fi
  rearm 20000000
  say "s2idle $i: back rc=$rc, wakeup count $(cat /sys/power/wakeup_count)"; dmesg >> $log
  cat /sys/kernel/debug/suspend_stats 2>/dev/null | head -12 >> $log
  say "after s2idle $i: usb buses $(usb_buses), dock superspeed: $(grep -l 5000\\\|10000 /sys/bus/usb/devices/*/speed 2>/dev/null | wc -l), phy errors $(dmesg | grep -c timed-out)"; sync
done
for c in $forced; do echo detect > "$c/status"; done
echo N > $p
say "done"
