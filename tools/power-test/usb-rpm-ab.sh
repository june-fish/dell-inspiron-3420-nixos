#!/usr/bin/env bash
# usb-rpm-ab.sh : run ON the laptop (on battery, ideally nothing in the
# USB-C ports). A/B of runtime PM for the USB controllers and their PHYs:
# power/control=on (as booted) vs auto, two rounds, backlight 0.
log=/var/log/dell-usb-rpm.log; exec > $log 2>&1
devs=$(for d in /sys/bus/platform/devices/*; do
  case "$(basename "$(readlink -f "$d/driver" 2>/dev/null)" 2>/dev/null)" in
    dwc3|dwc3-qcom-legacy|dwc3-qcom|xhci-hcd|qcom-qmp-combo-phy|qcom-snps-hs-femto-v2-phy|qcom-qmp-usb-phy) echo "$d";;
  esac; done)
# usbcore.autosuspend=-1 on the command line keeps every USB device and root
# hub awake, and with them the controllers: allow autosuspend (2 s) too.
set_rpm(){
  local delay=-1; [ "$1" = auto ] && delay=2000
  for u in /sys/bus/usb/devices/*; do [ -e "$u/power/autosuspend_delay_ms" ] && echo $delay > "$u/power/autosuspend_delay_ms" 2>/dev/null; [ -e "$u/power/control" ] && echo "$1" > "$u/power/control" 2>/dev/null; done
  for d in $devs; do echo "$1" > "$d/power/control" 2>/dev/null; done
}
bl=/sys/class/backlight/backlight/brightness; old=$(cat $bl); echo 0 > $bl
for r in 1 2; do
  set_rpm on; sleep 20; bash /root/pmeasure.sh 75 "usb rpm on (r$r)"
  set_rpm auto; sleep 20; bash /root/pmeasure.sh 75 "usb rpm auto (r$r)"
  echo "  suspended: $(for d in $devs; do [ "$(cat "$d/power/runtime_status")" = suspended ] && printf "%s " "$(basename "$d")"; done)"
  echo "  usb devices suspended: $(cat /sys/bus/usb/devices/*/power/runtime_status | grep -c suspended) of $(cat /sys/bus/usb/devices/*/power/runtime_status | wc -l)"
done
set_rpm on; echo "$old" > $bl
lsusb | wc -l; echo "done"
