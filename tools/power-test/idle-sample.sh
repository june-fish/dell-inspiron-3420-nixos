#!/bin/sh
# idle-sample.sh LABEL [SECONDS] : run ON the laptop, detached, and do not
# open an SSH session until it is done (each login starts a burst of session
# processes that shows up as wakeups and frequency jumps):
#   systemd-run --unit=pwr-idle --collect /run/current-system/sw/bin/sh /root/idle-sample.sh LABEL 30
# then read /var/log/power-idle-LABEL.txt a minute later.
# 20 s settle, then a SECONDS-long ftrace window with counters before/after:
# cpuidle residency, cpufreq residency, irq rates, timers, wakeups by task,
# CPU frequency and interconnect bandwidth changes. Works on the charger.
export PATH=/run/current-system/sw/bin
L=${1:-x}; W=${2:-30}; O=/var/log/power-idle-$L.txt; D=/sys/kernel/debug; T=$D/tracing
EV="irq/irq_handler_entry timer/timer_expire_entry timer/hrtimer_expire_entry sched/sched_wakeup power/cpu_frequency interconnect/icc_set_bw workqueue/workqueue_execute_start"
sleep 20
snap() {
  cat /proc/interrupts > /tmp/pi-int.$1
  for c in 0 1 2 3 4 5 6 7; do for s in /sys/devices/system/cpu/cpu$c/cpuidle/state*; do echo "cpu$c $(cat $s/name) $(cat $s/usage) $(cat $s/time)"; done; done > /tmp/pi-idle.$1
  for p in 0 4; do sed "s/^/p$p /" /sys/devices/system/cpu/cpufreq/policy$p/stats/time_in_state; done > /tmp/pi-freq.$1
  head -9 /proc/stat > /tmp/pi-stat.$1
}
{
echo "== $L $(date -Is) up $(cut -d' ' -f1 /proc/uptime) kernel $(uname -r) sessions $(loginctl list-sessions --no-legend | wc -l) bl $(cat /sys/class/backlight/backlight/brightness) bat $(cat /sys/class/power_supply/qcom-battmgr-bat/status) window ${W}s"
echo 0 > $T/tracing_on; echo nop > $T/current_tracer; echo > $T/trace
for e in $EV; do [ -e $T/events/$e/enable ] && echo 1 > $T/events/$e/enable; done
snap a; echo 1 > $T/tracing_on; sleep $W; echo 0 > $T/tracing_on; snap b
for e in $EV; do [ -e $T/events/$e/enable ] && echo 0 > $T/events/$e/enable; done
cat $T/trace > /tmp/pi-trace; echo > $T/trace
echo "-- cpuidle: entries/s and % of time per state"
awk -v W=$W 'NR==FNR{u[$1" "$2]=$3; t[$1" "$2]=$4; next} {k=$1" "$2; printf "%s %-14s %7.1f/s %5.1f%%\n", $1, $2, ($3-u[k])/W, ($4-t[k])/(W*10000)}' /tmp/pi-idle.a /tmp/pi-idle.b
echo "-- cpufreq time_in_state delta (10 ms units)"
awk 'NR==FNR{a[$1" "$2]=$3; next} {d=$3-a[$1" "$2]; if (d>0) printf "%s %s:%d  ", $1, $2, d} END{print ""}' /tmp/pi-freq.a /tmp/pi-freq.b
echo "-- cpu busy %"
awk 'NR==FNR{i[$1]=$5; tt=0; for(k=2;k<=9;k++) tt+=$k; t[$1]=tt; next} {tt=0; for(k=2;k<=9;k++) tt+=$k; printf "%s %.1f%%  ", $1, 100*(1-($5-i[$1])/(tt-t[$1]))} END{print ""}' /tmp/pi-stat.a /tmp/pi-stat.b
echo "-- irq deltas /s (>=0.5/s)"
awk -v W=$W 'NR==FNR{ if ($1 ~ /:$/) {s=0; for(i=2;i<=9;i++) s+=$i; a[$1]=s}; next} $1 ~ /:$/ {s=0; for(i=2;i<=9;i++) s+=$i; d=(s-a[$1])/W; if (d>=0.5) {n=""; for(i=10;i<=NF;i++) n=n" "$i; printf "%8.1f/s %s%s\n", d, $1, n}}' /tmp/pi-int.a /tmp/pi-int.b | sort -rn | head -20
echo "-- timers/s:"; grep ' timer_expire_entry' /tmp/pi-trace | grep -o 'function=[^ ]*' | sort | uniq -c | sort -rn | awk -v W=$W '{printf "%7.1f/s %s\n", $1/W, $2}' | head -12
echo "-- hrtimers/s:"; grep hrtimer_expire_entry /tmp/pi-trace | grep -o 'function=[^ ]*' | sort | uniq -c | sort -rn | awk -v W=$W '{printf "%7.1f/s %s\n", $1/W, $2}' | head -8
echo "-- work items/s:"; grep workqueue_execute_start /tmp/pi-trace | grep -o 'function [^ ]*' | sort | uniq -c | sort -rn | awk -v W=$W '{printf "%7.1f/s %s\n", $1/W, $2}' | head -12
echo "-- wakeups/s by task:"; grep sched_wakeup /tmp/pi-trace | grep -o 'comm=[^ ]*' | sort | uniq -c | sort -rn | awk -v W=$W '{printf "%7.1f/s %s\n", $1/W, $2}' | head -25
echo "-- total wakeups/s: $(( $(grep -c sched_wakeup /tmp/pi-trace) / W ))"
echo "-- cpu_frequency events: $(grep -c 'cpu_frequency:' /tmp/pi-trace); per cpu4 state changes:"; grep 'cpu_frequency:' /tmp/pi-trace | grep 'cpu_id=4' | awk '{print $(NF-1)}' | sort | uniq -c | sort -rn | head -8
echo "-- icc_set_bw events: $(grep -c 'icc_set_bw:' /tmp/pi-trace)"; grep 'icc_set_bw:' /tmp/pi-trace | grep -E 'ebi|osm_l3_slave' | sed 's/.*icc_set_bw: //' | cut -c1-150 | head -12
echo "-- cpu4 frequency timeline (ts freq), first 40"; grep 'cpu_frequency:' /tmp/pi-trace | grep 'cpu_id=4' | awk '{for(i=1;i<=NF;i++) if ($i ~ /^[0-9]+\.[0-9]+:$/) ts=$i; print ts, $(NF-1)}' | head -40
echo "-- end state: p0=$(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq) p4=$(cat /sys/devices/system/cpu/cpufreq/policy4/scaling_cur_freq)"; grep -A2 -E '^slv_ebi|^osm_l3_slave' $D/interconnect/interconnect_summary
rm -f /tmp/pi-trace
} > $O 2>&1
