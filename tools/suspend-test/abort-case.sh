#!/usr/bin/env bash
# abort-case.sh PHASE N : run one abort-bisect cycle on the Dell; prints PASS/HANG + abort line
D=$(dirname "$0")/dlan
for i in $(seq 1 40); do up=$(timeout 8 $D 'cut -d. -f1 /proc/uptime' 2>/dev/null); [ -n "$up" ] && [ "$up" -gt 75 ] && break; sleep 10; done
timeout 15 $D "systemctl is-active display-manager >/dev/null; : > /var/log/dell-dp-bisect.log; systemd-run --unit=dell-abort-\$RANDOM --no-block /root/dp-abort.sh $1 $2 >/dev/null" || { echo "ERR: cannot start"; exit 2; }
for i in $(seq 1 36); do sleep 10
  out=$(timeout 12 $D 'cat /var/log/dell-dp-bisect.log; echo "UPTIME $(cut -d. -f1 /proc/uptime)"' 2>/dev/null)
  up=$(echo "$out" | grep -o "UPTIME [0-9]*" | awk '{print $2}')
  if echo "$out" | grep -q "all done"; then echo "PASS $1 $2: $(echo "$out" | grep "abort $1 at $2:" | sed "s/.*at [0-9]* (armed)//" | tail -1 | cut -c27-200)"; exit 0; fi
  if [ -n "$up" ] && [ "$up" -lt 100 ]; then echo "HANG $1 $2"; exit 1; fi
done; echo "UNKNOWN $1 $2"; exit 3
