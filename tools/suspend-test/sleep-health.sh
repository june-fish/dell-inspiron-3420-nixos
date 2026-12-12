#!/run/current-system/sw/bin/bash
# sleep-health.sh: one-line-per-item device state snapshot for suspend tests
export PATH=/run/current-system/sw/bin
b=/sys/class/power_supply/qcom-battmgr-bat
echo "uptime $(cut -d' ' -f1 /proc/uptime) boot $(cat /proc/sys/kernel/random/boot_id | cut -c1-8)"
echo "bat $(cat $b/status) e=$(cat $b/energy_now) p=$(cat $b/power_now) cap=$(cat $b/capacity)"
echo "ac $(cat /sys/class/power_supply/qcom-battmgr-ac/online) usb $(cat /sys/class/power_supply/qcom-battmgr-usb/online)"
echo "input $(grep -c '^N:' /proc/bus/input/devices): $(grep '^N:' /proc/bus/input/devices | cut -d'"' -f2 | tr '\n' ',')"
echo "i2c-hid bound: $(ls /sys/bus/i2c/drivers/i2c_hid_of | grep -c -- -)"
for e in /sys/class/input/event*; do n=$(cat $e/device/name); done
echo "wifi $(nmcli -t -f DEVICE,STATE dev | grep wlp | tr '\n' ' ') ip $(ip -4 -br addr show wlp1s0 | awk '{print $3}')"
echo "bt $(bluetoothctl show 2>/dev/null | grep -E 'Powered|PowerState' | tr -d '\t' | tr '\n' ' ') rfkill $(rfkill -n -o SOFT list bluetooth)"
echo "usb $(lsusb | wc -l) devs, buses $(ls /sys/bus/usb/devices | grep -c ^usb), typec $(ls /sys/class/typec | tr '\n' ' ')"
echo "drm $(for c in /sys/class/drm/card*-eDP-1 /sys/class/drm/card*-DP-?; do echo -n "$(basename $c)=$(cat $c/status)/$(cat $c/enabled)/$(cat $c/dpms) "; done) bl $(cat /sys/class/backlight/*/brightness)"
echo "audio cards $(grep -c ']' /proc/asound/cards) sdw $(ls /sys/bus/soundwire/devices | grep -c '^sdw:') $(for d in /sys/bus/soundwire/devices/sdw:*; do echo -n "$(basename $d)=$(cat $d/status 2>/dev/null) "; done)"
echo "remoteprocs $(for r in /sys/class/remoteproc/*; do echo -n "$(cat $r/name)=$(cat $r/state) "; done)"
echo "suspend_stats $(grep -E '^(success|fail):' /sys/kernel/debug/suspend_stats | tr -d '\t\n')"
