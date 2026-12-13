#!/run/current-system/sw/bin/bash
export PATH=/run/current-system/sw/bin
P=/sys/module/main/parameters; log=/var/log/dell-dp-bisect.log; : > $log
sleep 10; systemctl stop display-manager; sleep 2
echo off > /sys/class/drm/card2-DP-2/status; sleep 3
echo 0 > /sys/power/pm_async
for n in "$@"; do
  echo "$n" > $P/abort_noirq_at; dmesg -C
  echo platform > /sys/power/pm_test; echo freeze > /sys/power/state; echo none > /sys/power/pm_test
  echo "#$n: $(dmesg | grep "PM bisect" | head -1 | cut -c16-)" >> $log
done
echo 0 > $P/abort_noirq_at; echo 1 > /sys/power/pm_async
echo detect > /sys/class/drm/card2-DP-2/status
echo "all done" >> $log; systemctl start display-manager
