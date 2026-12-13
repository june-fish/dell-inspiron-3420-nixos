#!/usr/bin/env bash
# dell-reboot.sh EXPECTED_DT [TIMEOUT_S]: hard-reboot the Dell over the tailnet,
# wait for a NEW boot (different boot_id) with dell.dt=EXPECTED_DT, print its IP.
# The live system joins as a new ephemeral node each boot; the SSD system
# keeps its Tailscale identity, so it comes back on the same address.
cd "$(dirname "$0")/.." || exit 1
O=(-o ControlPath=none -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o BatchMode=yes)
old=$(tools/dell-ip.sh)
oldboot=$(timeout 20 ssh "${O[@]}" "root@$old" 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null)
timeout 20 ssh "${O[@]}" "root@$old" 'echo b > /proc/sysrq-trigger' >/dev/null 2>&1
end=$((SECONDS + ${2:-900}))
while [ $SECONDS -lt $end ]; do
  sleep 10
  ip=$(tools/dell-ip.sh)
  [ -n "$ip" ] || continue
  b=$(timeout 15 ssh "${O[@]}" "root@$ip" "grep -q dell.dt=$1 /proc/cmdline && cat /proc/sys/kernel/random/boot_id" 2>/dev/null)
  if [ -n "$b" ] && [ "$b" != "$oldboot" ]; then echo "$ip"; exit 0; fi
done
echo "no new boot with dell.dt=$1" >&2; exit 1
