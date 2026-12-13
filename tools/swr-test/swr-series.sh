#!/run/current-system/sw/bin/bash
# swr-series.sh N : one enumeration try (amp on codec gpio2, uid 3) every ~8 s, log with timestamps
export PATH=/run/current-system/sw/bin
R=/sys/kernel/debug/regmap/217:250:1:0/registers
echo "0d43 01" > $R
for _ in $(seq 1 "${1:-60}"); do
  r=$(bash /root/swr-knob.sh s 0c 1 | grep -o "\[.*")
  t=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null)
  b=$(cat /sys/class/power_supply/*/status 2>/dev/null | tr "\n" ,)
  echo "$(date +%H:%M:%S) up=$(cut -d. -f1 /proc/uptime) $r temp=$t $b"
  sleep 4
done
echo "0043 08" > $R
