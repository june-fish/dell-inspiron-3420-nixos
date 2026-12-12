#!/run/current-system/sw/bin/bash
# swr-sweep.sh [VALUES...] : for each value, program the codec's SoundWire
# pad registers (TLMM_SWR_DATA_PINCFG 0x8005, TLMM_SWR_CLK_PINCFG 0x8006),
# re-initialise the SoundWire master (unbind/bind) and report what the bus
# does: bus clash, slave attach interrupts, enumerated devices.
# DATA_ONLY=1 keeps 0x8006 at 0; CLK_ONLY=1 keeps 0x8005 at 0.
export PATH=/run/current-system/sw/bin
R=/sys/kernel/debug/regmap/217:250:1:0/registers
M=; for m in /sys/bus/platform/devices/*wcd934x-soundwire*; do [ -e "$m" ] && { M=${m##*/}; break; }; done
DRV=/sys/bus/platform/drivers/qcom-soundwire
log=/var/log/dell-swr-sweep.log
echo "module soundwire_qcom +p" > /sys/kernel/debug/dynamic_debug/control
echo "module soundwire_bus +p" > /sys/kernel/debug/dynamic_debug/control
echo on > "/sys/bus/platform/devices/$M/power/control" 2>/dev/null
say(){ echo "$(date +%T) $*" | tee -a $log; }
for v in "$@"; do
  d=$v; c=$v
  [ "${DATA_ONLY:-}" = 1 ] && c=00
  [ "${CLK_ONLY:-}" = 1 ] && d=00
  echo "$M" > $DRV/unbind 2>/dev/null; sleep 1
  echo "8005 $d" > $R; echo "8006 $c" > $R
  dmesg -C
  echo "$M" > $DRV/bind 2>/dev/null; sleep 1
  echo on > "/sys/bus/platform/devices/$M/power/control" 2>/dev/null
  sleep 6
  st=""; for s in /sys/bus/soundwire/devices/sdw:*; do [ -e "$s" ] && st="$st $(basename "$s" | cut -c5-)=$(cat "$s/status" 2>/dev/null)"; done
  say "data=$d clk=$c: clash=$(dmesg | grep -c clsh) attach=$(dmesg | grep -c 'new slave attached') notchanged=$(dmesg | grep -c 'not changed') linkfail=$(dmesg | grep -c 'link status') cmderr=$(dmesg | grep -c -i 'cmd error') underflow=$(dmesg | grep -c underflow) enum=$(dmesg | grep -c -i 'enumerat') devs:$st"
  dmesg | grep -i -E "slave|clsh|enum|devid|sdw" | grep -v "new slave attached" | head -4 | cut -c40-160 | sed 's/^/    /' | tee -a $log
done
