#!/run/current-system/sw/bin/bash
# dp-skip.sh LIST : DP-2 lit, full pm_test=platform cycle, noirq callbacks of LIST skipped
export PATH=/run/current-system/sw/bin
P=/sys/module/main/parameters; log=/var/log/dell-dp-bisect.log
sleep 20
echo "$1" > $P/skip_noirq
echo "$(date -Is) skip=[$1] (armed)" >> $log; sync
dmesg -C
PMTEST=platform /root/dp-bisect.sh "skip" 39
echo "$(date -Is) skipped: $(dmesg | grep -c "PM bisect: skipping")" >> $log
echo > $P/skip_noirq
echo "$(date -Is) all done" >> $log
systemctl start display-manager
