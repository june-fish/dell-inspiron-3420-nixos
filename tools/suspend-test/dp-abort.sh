#!/run/current-system/sw/bin/bash
# dp-abort.sh PHASE N : DP-2 lit, pm_async=0, abort suspend at the N-th device of PHASE (late|noirq)
export PATH=/run/current-system/sw/bin
P=/sys/module/main/parameters
log=/var/log/dell-dp-bisect.log
sleep 20
echo 0 > /sys/power/pm_async
echo 0 > $P/abort_late_at; echo 0 > $P/abort_noirq_at
echo "$2" > "$P/abort_$1_at"
echo "$(date -Is) abort $1 at $2 (armed)" >> $log; sync
dmesg -C
PMTEST=platform /root/dp-bisect.sh "abort-$1-$2" 39
echo "$(date -Is) abort $1 at $2: $(dmesg | grep "PM bisect" | head -1 | cut -c16-)" >> $log
echo 0 > $P/abort_late_at; echo 0 > $P/abort_noirq_at; echo 1 > /sys/power/pm_async
echo "$(date -Is) all done" >> $log
systemctl start display-manager
