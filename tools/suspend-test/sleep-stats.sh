#!/run/current-system/sw/bin/bash
# sleep-stats.sh SECS [nowdt|pet|keep] [TAG]: one s2idle cycle with an RTC wake; logs
# the SoC sleep statistics (AOSS/CX/DDR), cpuidle state use and wake reason.
export PATH=/run/current-system/sw/bin
secs=${1:-20}; wd=${2:-nowdt}; tag=${3:-}
log=/var/log/dell-sleep-stats.log
p=/sys/module/qcom_wdt/parameters
say(){ echo "$(date -Is) $*" >> $log; sync; }
restore(){ echo N > $p/keep_running_in_suspend; [ -w $p/suspend_pet_s ] && echo 0 > $p/suspend_pet_s
  [ "$(cat $p/keep_running_in_suspend)" = N ] || say "WARNING: keep_running_in_suspend still $(cat $p/keep_running_in_suspend)"; }
trap restore EXIT
snap(){
  for f in aosd cxsd ddr adsp; do [ -e /sys/kernel/debug/qcom_stats/$f ] && echo "  $f: $(tr '\n' ' ' < /sys/kernel/debug/qcom_stats/$f)"; done
  for c in 0 4; do for s in /sys/devices/system/cpu/cpu$c/cpuidle/state*; do
    echo "  cpu$c $(cat $s/name): usage=$(cat $s/usage) rejected=$(cat $s/rejected) s2idle=$(cat $s/s2idle/usage 2>/dev/null)"; done; done
  [ -e /sys/kernel/debug/pm_genpd/power-domain-cpu-cluster0/idle_states ] && sed 's/^/  cluster: /' /sys/kernel/debug/pm_genpd/power-domain-cpu-cluster0/idle_states
  [ -e /sys/power/suspend_stats/last_hw_sleep ] && echo "  last_hw_sleep=$(cat /sys/power/suspend_stats/last_hw_sleep)"
}
mono(){ awk '/^now at/{print $3/1e9; exit}' /proc/timer_list; }
boot(){ cut -d' ' -f1 /proc/uptime; }
case $wd in
  pet) echo Y > $p/keep_running_in_suspend; echo $((secs + 60)) > $p/suspend_pet_s;;
  keep) echo Y > $p/keep_running_in_suspend;;
  *) echo N > $p/keep_running_in_suspend;;
esac
say "=== sleep-stats secs=$secs wd=$wd tag=$tag $(uname -r) $(readlink /run/current-system | cut -c12-19) keep=$(cat $p/keep_running_in_suspend) bat=$(cat /sys/class/power_supply/qcom-battmgr-bat/status) $(cat /sys/class/power_supply/qcom-battmgr-bat/capacity)%"
snap >> $log
cp /proc/interrupts /run/sleep-stats-irq-before
m0=$(mono); b0=$(boot)
rtcwake -m no -s $secs >/dev/null
T=/sys/kernel/tracing
echo 0 > $T/tracing_on; echo > $T/trace; echo 8192 > $T/buffer_size_kb
echo 1 > $T/events/irq/irq_handler_entry/enable; echo 1 > $T/events/power/suspend_resume/enable; echo 1 > $T/events/ipi/ipi_raise/enable 2>/dev/null; echo 1 > $T/events/rpmh/enable 2>/dev/null
echo 1 > $T/tracing_on
systemctl start systemd-suspend.service; rc=$?
m1=$(mono); b1=$(boot)
echo 0 > $T/tracing_on; echo 0 > $T/events/irq/irq_handler_entry/enable; echo 0 > $T/events/power/suspend_resume/enable; echo 0 > $T/events/ipi/ipi_raise/enable 2>/dev/null; echo 0 > $T/events/rpmh/enable 2>/dev/null
cat $T/trace > /var/log/dell-sleep-stats-trace.txt
cp /proc/interrupts /run/sleep-stats-irq-after
say "back rc=$rc slept $(awk "BEGIN{print ($b1-$b0)-($m1-$m0)}") s"
snap >> $log
dmesg | grep -E "Triggering wakeup|petted|PM: suspend (entry|exit)|PM: .*wakeup|rpmh|psci" | tail -8 | sed 's/^/  /' >> $log
echo "  irqs during the sleep:" >> $log
paste <(awk '{s=0; for(i=2;i<=9;i++) s+=$i; print $1, s}' /run/sleep-stats-irq-before) <(awk '{s=0; for(i=2;i<=9;i++) s+=$i; print s, $NF, $(NF-1)}' /run/sleep-stats-irq-after) | awk '$3-$2>0 {print "   ", $3-$2, $1, $5, $4}' | sort -k1 -rn | head -8 >> $log
echo "  interrupts while in s2idle (from the trace):" >> $log
awk '/machine_suspend.*begin/{on=1; next} /machine_suspend.*end/{on=0} on && /irq_handler_entry/{n[$NF]++} on && /ipi_raise/{n["ipi_raise"]++} END{for(k in n) print "   ", n[k], k}' /var/log/dell-sleep-stats-trace.txt | sort -k1 -rn | head -12 >> $log
say "=== done"
