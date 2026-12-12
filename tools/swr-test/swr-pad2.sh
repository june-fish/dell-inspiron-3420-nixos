#!/run/current-system/sw/bin/bash
export PATH=/run/current-system/sw/bin
G=/nix/store/0icvw48yx1dm5v85j2a23840af9his6m-libgpiod-2.2.4/bin
R=/sys/kernel/debug/regmap/217:250:1:0/registers
M=; for m in /sys/bus/platform/devices/*wcd934x-soundwire*; do [ -e "$m" ] && { M=${m##*/}; break; }; done
DRV=/sys/bus/platform/drivers/qcom-soundwire
log=/var/log/dell-swr-pad2.log; : > $log
amps(){ systemctl stop dell-wsa-power 2>/dev/null; systemd-run --unit=dell-wsa-power --no-block $G/gpioset -c gpiochip4 "1=$1" "2=$1" >/dev/null 2>&1; }
echo "803e 10" > $R; echo "803f 60" > $R
run(){ d=$1; c=$2
  echo "$M" > $DRV/unbind 2>/dev/null; sleep 0.5; amps 0
  echo "8005 $d" > $R; echo "8006 $c" > $R
  dmesg -C; echo "$M" > $DRV/bind 2>/dev/null; sleep 0.5; echo on > "/sys/bus/platform/devices/$M/power/control" 2>/dev/null; sleep 1.5
  c0=$(dmesg | grep -c clsh)
  amps 1; sleep 3
  st=""; for s in /sys/bus/soundwire/devices/sdw:*; do st="$st$(cut -c1-3 "$s/status")"; done
  regs=$(cat /sys/kernel/debug/soundwire/master-0-0/qualcomm-sdw/qualcomm-registers 2>/dev/null)
  g(){ echo "$regs" | grep -E "^0x0*$1:" | awk "{print \$2}"; }
  echo "data=$d clk=$c: clash-init=$c0 clash=$(dmesg | grep -c clsh) attach=$(dmesg | grep -c "new slave attached") devs=$st SLV=$(g 1090) ENUM1=$(g 538)/$(g 53c) ENUM2=$(g 540)/$(g 544)" >> $log
}
for hi in 00 10 20 30 40 80 c0; do for lo in 00 02 0a 0f; do v=$(printf "%02x" $(( 0x$hi | 0x$lo ))); run $v 00; done; done
for v in 10 20 40 80 c0 ff; do run 00 $v; done
echo "8005 00" > $R; echo "8006 00" > $R
echo "done" >> $log
