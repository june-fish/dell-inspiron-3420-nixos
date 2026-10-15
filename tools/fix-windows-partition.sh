#!/usr/bin/env bash
# Restore the Windows partition (nvme0n1p7) to the size of its NTFS
# filesystem. Only p7's size changes (167772160 -> 385146880 sectors, same
# start 804864); every other field of the table is identical. Backups of the
# old table and the NTFS boot sectors are in
# /home/user/dell3420-windows-backup/2026-10-15-partition-fix/.
set -euo pipefail
B=/home/user/dell3420-windows-backup/2026-10-15-partition-fix
IP=$("$(dirname "$0")/dell-ip.sh")
O=(-o ControlPath=none -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
echo "Dell at $IP"
scp -q "${O[@]}" "$B/partition-table-restored.sfdisk" "root@$IP:/tmp/pt.sfdisk"
ssh "${O[@]}" "root@$IP" '
set -e
if grep -q nvme0n1 /proc/mounts; then echo "an NVMe partition is mounted; stopping"; exit 1; fi
cur=$(cat /sys/class/block/nvme0n1p7/size)
if [ "$cur" != 167772160 ]; then echo "p7 is $cur sectors, not the expected 167772160; stopping"; exit 1; fi
sfdisk --no-act /dev/nvme0n1 < /tmp/pt.sfdisk > /tmp/dry.log 2>&1 || { tail -5 /tmp/dry.log; exit 1; }
echo "dry run ok"
sfdisk --no-reread /dev/nvme0n1 < /tmp/pt.sfdisk 2>&1 | tail -3
partx -u /dev/nvme0n1 || true
sleep 1
echo "p7 size now $(cat /sys/class/block/nvme0n1p7/size) sectors"
mkdir -p /run/wincheck
if mount -t ntfs3 -o ro /dev/nvme0n1p7 /run/wincheck; then
  echo "Windows partition mounts again:"; df -h /run/wincheck | tail -1; umount /run/wincheck
else
  dmesg | grep ntfs3 | tail -3
fi'
