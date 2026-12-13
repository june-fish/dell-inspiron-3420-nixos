#!/run/current-system/sw/bin/bash
# swr-probe2.sh LABEL DATA CLK NPL MODE : MODE=before (amps on before master init) | after (power-cycle after init)
export PATH=/run/current-system/sw/bin
G=/nix/store/0icvw48yx1dm5v85j2a23840af9his6m-libgpiod-2.2.4/bin
R=/sys/kernel/debug/regmap/217:250:1:0/registers
M=; for m in /sys/bus/platform/devices/*wcd934x-soundwire*; do [ -e "$m" ] && { M=${m##*/}; break; }; done
DRV=/sys/bus/platform/drivers/qcom-soundwire
label=$1 d=$2 c=$3 npl=$4 mode=${5:-before}
amps(){ systemctl stop dell-wsa-power 2>/dev/null; systemd-run --unit=dell-wsa-power --no-block $G/gpioset -c gpiochip4 "1=$1" "2=$1" >/dev/null 2>&1; }
echo "$M" > $DRV/unbind 2>/dev/null; sleep 1
if [ "$mode" = before ]; then amps 0; sleep 0.5; amps 1; sleep 1; else amps 0; fi
echo "8005 $d" > $R; echo "8006 $c" > $R
[ -n "$npl" ] && [ "$npl" != keep ] && echo "803e $npl" > $R
dmesg -C
echo "$M" > $DRV/bind 2>/dev/null; sleep 1
echo on > "/sys/bus/platform/devices/$M/power/control" 2>/dev/null
sleep 2
[ "$mode" = after ] && { amps 1; sleep 4; }
sleep 2
st=""; for s in /sys/bus/soundwire/devices/sdw:*; do st="$st $(basename "$s" | cut -c17-)=$(cat "$s/status")"; done
regs=$(cat /sys/kernel/debug/soundwire/master-0-0/qualcomm-sdw/qualcomm-registers 2>/dev/null)
g(){ echo "$regs" | grep -E "^0x0*$1:" | awk "{print \$2}"; }
echo "$label $mode data=$d clk=$c npl=$npl: clash=$(dmesg | grep -c clsh) attach=$(dmesg | grep -c "new slave attached") notchg=$(dmesg | grep -c "not changed") cmderr=$(dmesg | grep -c -i "cmd error") devs:$st | COMP_STATUS=$(g 14) INTR=$(g 200) SLV_STATUS=$(g 1090) ENUM1=$(g 538)/$(g 53c) ENUM2=$(g 540)/$(g 544) FRAME=$(g 101c) MCP_CFG=$(g 1048) PARAMS=$(g 100)"
