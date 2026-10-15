#!/usr/bin/env bash
# Copy the GPU zap shader and the ADSP image from the Windows driver backup
# (/home/user/dell3420-windows-backup/windows-drivers.tar) to the boot stick
# as /dell-firmware/, the fallback dell-gpu-firmware uses when the Windows
# partition is unusable. Run from a boot without the ADSP. Redo after every
# full image write.
set -euo pipefail
host=${1:-root@$(dirname "$0")/dell-ip.sh}
case "$host" in *dell-ip.sh) host=root@$("$(dirname "$0")/dell-ip.sh");; esac
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
tar -C "$t" -xf /home/user/dell3420-windows-backup/windows-drivers.tar \
  --wildcards '*qcdx8180*/qcdxkmsuc8180.mbn' '*qcsubsys_ext_adsp8180*/qcadsp8180.mbn'
O="-o ControlPath=none -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
for f in qcdxkmsuc8180.mbn qcadsp8180.mbn; do
  src=$(find "$t" -name "$f" | head -n 1)
  ssh $O "$host" "set -e; mkdir -p /mnt/stick; mountpoint -q /mnt/stick || mount -t vfat /dev/disk/by-label/DELLLIVE /mnt/stick; mkdir -p /mnt/stick/dell-firmware; cat > /mnt/stick/dell-firmware/$f; sync; umount /mnt/stick" < "$src"
  echo "$f installed on the stick"
done
