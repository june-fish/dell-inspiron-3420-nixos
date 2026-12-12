#!/run/current-system/sw/bin/bash
# dp-bisect.sh LABEL CONNECTORS... : with GDM stopped, light the given connectors with kmscube
# (or none), then run a pm_test=platform suspend (late/noirq phases, no firmware sleep) with the
# watchdog running. A hang resets the machine; the log says which configuration hung.
export PATH=/run/current-system/sw/bin:/nix/store/mibi6n7krqizpjx2ldfrip195zg0rkdn-libdrm-2.4.133-bin/bin:/nix/store/xs6jl3fsh7p93zbf0z44d5hzvm129b4s-kmscube-unstable-2023-09-25/bin
log=/var/log/dell-dp-bisect.log
say(){ echo "$(date -Is) $*" >> $log; sync; }
label=$1; shift
systemctl stop display-manager 2>/dev/null; sleep 2
pkill kmscube 2>/dev/null; sleep 1
for c in "$@"; do kmscube -D /dev/dri/card2 -n "$c" -c 100000 >/dev/null 2>&1 & done
sleep 4
st=""; for c in /sys/class/drm/card2-*/; do st="$st $(basename "$c" | cut -c7-)=$(cat "$c/enabled")"; done
echo Y > /sys/module/qcom_wdt/parameters/keep_running_in_suspend
busctl set-property org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager RuntimeWatchdogUSec t 40000000
say "$label: connectors lit:$st -> pm_test ${PMTEST:-platform}"
echo "${PMTEST:-platform}" > /sys/power/pm_test
if echo freeze > /sys/power/state; then rc=0; else rc=1; fi
echo none > /sys/power/pm_test
busctl set-property org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager RuntimeWatchdogUSec t 20000000
say "$label: back rc=$rc"
pkill kmscube 2>/dev/null
