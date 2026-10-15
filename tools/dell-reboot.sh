#!/usr/bin/env bash
# dell-reboot.sh EXPECTED_DT [TIMEOUT_S]: hard-reboot the Dell over the tailnet,
# wait for a NEW online node booted with dell.dt=EXPECTED_DT, print its IP.
cd "$(dirname "$0")/.."
O=(-o ControlPath=none -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o BatchMode=yes)
old=$(tools/dell-ip.sh)
timeout 20 ssh "${O[@]}" "root@$old" 'echo b > /proc/sysrq-trigger' >/dev/null 2>&1
end=$((SECONDS + ${2:-900}))
while [ $SECONDS -lt $end ]; do
  sleep 10
  ip=$(tools/dell-ip.sh)
  [ -n "$ip" ] && [ "$ip" != "$old" ] || continue
  if timeout 15 ssh "${O[@]}" "root@$ip" "grep -q dell.dt=$1 /proc/cmdline" 2>/dev/null; then echo "$ip"; exit 0; fi
done
echo "no new node with dell.dt=$1" >&2; exit 1
