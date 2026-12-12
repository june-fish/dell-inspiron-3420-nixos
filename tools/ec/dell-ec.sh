#!/bin/sh
# dell-ec: talk to the laptop's embedded controller (ENE, I2C 0x70 on the
# bus from usb-test/ec; ACPI \_SB.IC10). Same request/response framing as
# the Lenovo Yoga C630 EC (drivers/platform/arm64/lenovo-yoga-c630.c):
# request block at command 0x02, response block at command 0x01.
#   dell-ec read REG          EC RAM byte (command 0xB0)
#   dell-ec write REG VAL     EC RAM byte (command 0xB1)
#   dell-ec dump              all 256 RAM bytes
#   dell-ec os-present on|off reg 0xA3 bit 6, as Windows' keyboard _PS0/_REG
#   dell-ec screen-off        reg 0x0C |= 0x04, Windows' modern-standby
#   dell-ec screen-on         reg 0x0C |= 0x08   "screen off/on" notifications
#   dell-ec event             fetch the next EC event (command 0x84)
# With the kernel driver (dell-inspiron-3420-ec) bound, the RAM is reached
# through the driver's regmap in debugfs instead, so that the two do not
# interleave requests; the driver sets "OS present" and fetches the events
# itself, and `event` is refused.
# Findings so far: STATUS.md, "Embedded controller".
set -eu
bus=
for a in /sys/bus/i2c/devices/i2c-*; do
	case "$(readlink -f "$a")" in *a84000.i2c*) bus=${a##*-} ;; esac
done
[ -n "$bus" ] || { echo "dell-ec: no EC bus (i2c@a84000) in this device tree" >&2; exit 1; }
req() { i2ctransfer -y "$bus" w6@0x70 0x02 "$1" "${2:-0}" "${3:-0}" 0 0; }
resp() { i2ctransfer -y "$bus" w1@0x70 0x01 r6; }
rd() { req 0xB0 "$1"; resp | cut -d' ' -f1; }
wr() { req 0xB1 "$1" "$2"; }
map=/sys/kernel/debug/regmap/$bus-0070-ram/registers
if [ -e "/sys/bus/i2c/devices/$bus-0070/driver" ]; then
	[ -r "$map" ] || { echo "dell-ec: the kernel driver is bound but $map is missing" >&2; exit 1; }
	rd() { echo "0x$(grep "^$(printf '%02x' $(($1))): " "$map" | cut -d' ' -f2)"; }
	wr() { printf '%x %x' $(($1)) $(($2)) > "$map"; }
	# One pass over the regmap file instead of 256.
	[ "${1:-}" != dump ] || { cut -d' ' -f2 "$map" | paste -d' ' - - - - - - - - - - - - - - - - |
		{ n=0; while read -r l; do printf '%x0: %s\n' $n "$l"; n=$((n + 1)); done; }; exit 0; }
	[ "${1:-}" != event ] || { echo "dell-ec: the kernel driver fetches the events" >&2; exit 1; }
fi
case "${1:-}" in
read) rd "$2" ;;
write) wr "$2" "$3" ;;
dump)
	for hi in 0 1 2 3 4 5 6 7 8 9 a b c d e f; do
		printf '%s0:' "$hi"
		for lo in 0 1 2 3 4 5 6 7 8 9 a b c d e f; do v=$(rd "0x$hi$lo"); printf ' %s' "${v#0x}"; done
		echo
	done ;;
os-present)
	v=$(rd 0xA3)
	case "$2" in on) v=$((v | 0x40)) ;; off) v=$((v & 0xBF)) ;; *) exit 2 ;; esac
	wr 0xA3 "$v" ;;
screen-off) wr 0x0C $(($(rd 0x0C) | 0x04)) ;;
screen-on) wr 0x0C $(($(rd 0x0C) | 0x08)) ;;
event) req 0x84; resp ;;
*) grep '^#   dell-ec' "$0" | cut -c5-; exit 2 ;;
esac
