#!/usr/bin/env bash
# pmeasure.sh SECONDS LABEL : average battery discharge power over SECONDS (1 s samples)
b=/sys/class/power_supply/qcom-battmgr-bat
n=0; s=0; min=999999999; max=0
end=$(( $(date +%s) + $1 ))
while [ "$(date +%s)" -lt "$end" ]; do
  p=$(cat "$b/power_now"); p=${p#-}; s=$((s+p)); n=$((n+1))
  [ "$p" -lt "$min" ] && min=$p; [ "$p" -gt "$max" ] && max=$p
  sleep 1
done
printf "%-28s avg %5.2f W  min %5.2f  max %5.2f  (%d samples, bl %s, %s)\n" "$2" "$(echo "$s $n" | awk '{print $1/$2/1e6}')" "$(echo "$min" | awk '{print $1/1e6}')" "$(echo "$max" | awk '{print $1/1e6}')" "$n" "$(cat /sys/class/backlight/*/brightness)" "$(cat "$b/status")"
