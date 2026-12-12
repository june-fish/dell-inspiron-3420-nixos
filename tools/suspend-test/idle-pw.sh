#!/run/current-system/sw/bin/bash
# idle-pw.sh SECS [dpms-off]: mean power_now over SECS after a 30 s settle, optionally with the display off (mutter power save)
export PATH=/run/current-system/sw/bin
b=/sys/class/power_supply/qcom-battmgr-bat; log=/var/log/dell-idle-pw.log
# the graphical session on seat0
u=$(loginctl list-sessions --no-legend | awk '$4=="seat0"{print $3; exit}')
ms(){ sudo -u $u DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id -u $u)/bus gdbus call --session --dest org.gnome.Mutter.DisplayConfig --object-path /org/gnome/Mutter/DisplayConfig --method org.freedesktop.DBus.Properties.Set org.gnome.Mutter.DisplayConfig PowerSaveMode "<int32 $1>" >/dev/null; }
[ "${2:-}" = dpms-off ] && ms 3
sleep 30
s=0; n=0
for i in $(seq 1 $1); do p=$(cat $b/power_now); s=$((s - p)); n=$((n+1)); sleep 1; done
[ "${2:-}" = dpms-off ] && ms 0
echo "$(date -Is) mode=${2:-on} bl=$(cat /sys/class/backlight/*/brightness) mean $(awk "BEGIN{printf \"%.3f\", $s/$n/1e6}") W over $n s, $(cat $b/status), $(uname -r)" >> $log
