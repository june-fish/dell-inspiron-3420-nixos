#!/usr/bin/env bash
cd /home/user/Documents/code/dellimg
T=$CLAUDE_JOB_DIR/tmp/icc
O=(-o ControlPath=none -o ControlMaster=no -o ConnectTimeout=15 -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
# After a hang the stick's live system comes up (USB boots first): restore the
# good tree and GRUB config on DELLBOOT from wherever we are, then make sure
# the SSD system is running before the next variant.
restore_good() {
  local ip; ip=$(tools/dell-ip.sh)
  timeout 60 ssh "${O[@]}" root@$ip 'if [ -d /boot/EFI/dell-linux ]; then b=/boot; else mkdir -p /mnt/sb; mountpoint -q /mnt/sb || mount /dev/disk/by-label/DELLBOOT /mnt/sb; b=/mnt/sb; fi; cd $b/EFI/dell-linux && cp current-good.dtb current.dtb && cp grub-good.cfg grub.cfg && sed -i "s/^pending=1$/pending=0/" grubenv && sync && echo "restored on $(grep -o dell.dt=[a-z-]* /proc/cmdline)"; cd /; [ $b = /mnt/sb ] && umount /mnt/sb; for b in /sys/class/backlight/*; do echo 0 > $b/brightness; done' >> $T/results.txt 2>&1
  if ! timeout 20 ssh "${O[@]}" root@$ip 'grep -q dell.dt=ssd /proc/cmdline'; then
    echo "on the live system: one-shot back to the SSD" >> $T/results.txt
    tools/boot-ssd-once.sh "$ip" >/dev/null 2>&1
    tools/dell-reboot.sh ssd 900 >> $T/results.txt 2>&1
    ip=$(tools/dell-ip.sh); timeout 30 ssh "${O[@]}" root@$ip 'for b in /sys/class/backlight/*; do echo 0 > $b/brightness; done'
  fi
}
for n in interconnect-mc-virt interconnect-camnoc-virt interconnect-qup-virt soc/interconnect@1500000 soc/interconnect@1620000 soc/interconnect@16e0000 soc/interconnect@1700000 soc/interconnect@1720000 soc/interconnect@1740000 soc/interconnect@9680000; do
  name=$(echo $n | tr '/@' '__')
  cp $CLAUDE_JOB_DIR/tmp/ssd.dtb $T/$name.dtb; chmod u+w $T/$name.dtb
  nix shell nixpkgs#dtc -c sh -c "fdtput -t s $T/$name.dtb /$n status okay && fdtput -t s $T/$name.dtb /soc/rsc@18200000/bcm-voter status okay"
  echo "=== $n ($(date +%H:%M))" >> $T/results.txt
  timeout 1500 tools/power-test/with-dtb.sh $T/$name.dtb "icc:$name" >> $T/results.txt 2>&1
  echo "exit $?" >> $T/results.txt
  restore_good
done
echo ALLDONE >> $T/results.txt
