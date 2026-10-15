#!/usr/bin/env bash
# stick-add-entry.sh IP NEW_ID TEMPLATE_ID DTB_FILE "TITLE SUFFIX" [default]
# From a known-good boot (stick writable): copy DTB_FILE to the stick and add
# a GRUB entry NEW_ID cloned from TEMPLATE_ID with that device tree and
# dell.dt=NEW_ID. With "default", make it the next boot (grub.cfg line 10
# default, rotate=0). An existing NEW_ID entry is replaced.
set -euo pipefail
ip=$1 id=$2 tmpl=$3 dtb=$4 title=$5 def=${6:-}
O=(-o ControlPath=none -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
scp -q "${O[@]}" "$dtb" "root@$ip:/tmp/$(basename "$dtb")"
args=$(printf '%q ' "$id" "$tmpl" "$(basename "$dtb")" "$title" "$def")
ssh "${O[@]}" "root@$ip" "bash -s -- $args" <<'REMOTE'
set -euo pipefail
id=$1 tmpl=$2 dtb=$3 title=$4 def=$5
mkdir -p /mnt/stick
mountpoint -q /mnt/stick || mount -t vfat /dev/disk/by-label/DELLLIVE /mnt/stick
cp "/tmp/$dtb" /mnt/stick/boot/dtb/
c=/mnt/stick/EFI/BOOT/grub.cfg
# drop an old entry with this id
awk -v id="$id" '$0 ~ "--id "id" \\{" {skip=1} !skip {print} skip && /^}/ {skip=0}' "$c" > /tmp/grub.new
awk -v t="$tmpl" '$0 ~ "--id "t" \\{" {s=1} s {print} s && /^}/ {s=0}' "$c" |
  sed -E "s/--id $tmpl \{/--id $id {/; s/(menuentry '[^']*)'/\1, $title'/; s/dell\.dt=$tmpl( |$)/dell.dt=$id\1/; s#/boot/dtb/[A-Za-z0-9._-]+\.dtb#/boot/dtb/$dtb#g" > /tmp/entry.cfg
[ -s /tmp/entry.cfg ] || { echo "template entry $tmpl not found"; exit 1; }
printf '\n' >> /tmp/grub.new; cat /tmp/entry.cfg >> /tmp/grub.new
cp /tmp/grub.new "$c"
if [ "$def" = default ]; then
  sed -i -E "10s/set default=[A-Za-z0-9-]+/set default=$id/" "$c"
  sed -i 's/^rotate=1$/rotate=0/' /mnt/stick/EFI/BOOT/grubenv
fi
grep -E "^menuentry" "$c" | cut -c1-90
grep -A8 -- "--id $id {" "$c" | grep -oE "devicetree [^;]*|dell\.dt=[a-z0-9-]*|cma=[^ ]*|msm\.kms_no_iommu=1" | sort -u
sed -n 10p "$c"; grep ^rotate /mnt/stick/EFI/BOOT/grubenv
sync; umount /mnt/stick
REMOTE
