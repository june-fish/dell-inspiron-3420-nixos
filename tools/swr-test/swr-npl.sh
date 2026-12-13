#!/run/current-system/sw/bin/bash
export PATH=/run/current-system/sw/bin
G=/nix/store/0icvw48yx1dm5v85j2a23840af9his6m-libgpiod-2.2.4/bin
R=/sys/kernel/debug/regmap/217:250:1:0/registers
M=; for m in /sys/bus/platform/devices/*wcd934x-soundwire*; do [ -e "$m" ] && { M=${m##*/}; break; }; done
DRV=/sys/bus/platform/drivers/qcom-soundwire
log=/var/log/dell-swr-npl.log; : > $log
amps(){ systemctl stop dell-wsa-power 2>/dev/null; systemd-run --unit=dell-wsa-power --no-block $G/gpioset -c gpiochip4 "1=$1" "2=$1" >/dev/null 2>&1; }
echo "8005 00" > $R; echo "8006 00" > $R
for a in 00 10 20 30; do for b in 00 20 40 60 80 a0 c0 e0; do
  echo "$M" > $DRV/unbind 2>/dev/null; sleep 0.5; amps 0
  echo "803e $a" > $R; echo "803f $b" > $R
  dmesg -C; echo "$M" > $DRV/bind 2>/dev/null; sleep 0.5; echo on > "/sys/bus/platform/devices/$M/power/control" 2>/dev/null; sleep 1.5
  amps 1; sleep 3
  st=""; for s in /sys/bus/soundwire/devices/sdw:*; do st="$st$(cut -c1-3 "$s/status")"; done
  regs=$(cat /sys/kernel/debug/soundwire/master-0-0/qualcomm-sdw/qualcomm-registers 2>/dev/null)
  g(){ echo "$regs" | grep -E "^0x0*$1:" | awk "{print \$2}"; }
  echo "803e=$a 803f=$b: clash=$(dmesg | grep -c clsh) attach=$(dmesg | grep -c "new slave attached") devs=$st SLV=$(g 1090) ENUM1=$(g 538)/$(g 53c) ENUM2=$(g 540)/$(g 544) INTR=$(g 200)" >> $log
done; done
echo "803e 10" > $R; echo "803f 60" > $R
echo "done" >> $log
