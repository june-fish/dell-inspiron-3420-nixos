#!/usr/bin/env bash
# swr-swap.sh "<regpoke args; ...>" [soundwire-qcom args]  -- reload the SoundWire stack safely
POKES=$1; shift
M=wcd934x-soundwire.12.auto
echo on > /sys/bus/platform/devices/$M/power/control 2>/dev/null; sleep 1
echo sound > /sys/bus/platform/drivers/msm-snd-sdm845/unbind 2>/dev/null
rmmod snd_soc_wsa881x || exit 1
rmmod soundwire_qcom || exit 1
IFS=';'; for p in $POKES; do [ -n "$p" ] && eval "insmod /tmp/regpoke.ko $p" 2>/dev/null; done; unset IFS
dmesg -C
insmod /tmp/soundwire-qcom.ko "$@" || exit 1
echo on > /sys/bus/platform/devices/$M/power/control
modprobe snd_soc_wsa881x
sleep 1
echo sound > /sys/bus/platform/drivers/msm-snd-sdm845/bind
sleep 5
echo "slave0-errors=$(dmesg | grep -c 'trf on Slave 0') clash=$(dmesg | grep -c clsh) linkfail=$(dmesg | grep -c 'link status') oops=$(dmesg | grep -c 'Internal error') $(for d in /sys/bus/soundwire/devices/sdw:*; do printf '%s ' "$(cat "$d/status")"; done)"
