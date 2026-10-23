#!/usr/bin/env bash
D=$(dirname "$0")/dlan
for i in $(seq 1 40); do up=$(timeout 8 $D 'cut -d. -f1 /proc/uptime' 2>/dev/null); [ -n "$up" ] && [ "$up" -gt 75 ] && break; sleep 10; done
start=$(timeout 8 $D 'cut -d. -f1 /proc/uptime')
timeout 15 $D ": > /var/log/dell-dp-bisect.log; systemd-run --unit=dell-skip-\$RANDOM --no-block /root/dp-skip.sh '$1' >/dev/null 2>&1" || { echo "ERR start"; exit 2; }
for i in $(seq 1 36); do sleep 10
  out=$(timeout 12 $D 'cat /var/log/dell-dp-bisect.log; echo "UPTIME $(cut -d. -f1 /proc/uptime)"' 2>/dev/null)
  up=$(echo "$out" | grep -o "UPTIME [0-9]*" | awk '{print $2}')
  if echo "$out" | grep -q "all done"; then echo "PASS [$1] $(echo "$out" | grep -o "skipped: [0-9]*") $(echo "$out" | grep -o "back rc=[0-9]*")"; exit 0; fi
  if [ -n "$up" ] && [ "$up" -lt "$start" ]; then echo "HANG [$1]"; exit 1; fi
done; echo "UNKNOWN [$1]"; exit 3
