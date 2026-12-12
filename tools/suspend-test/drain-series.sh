#!/run/current-system/sw/bin/bash
# drain-series.sh SECS CONFIG...: one drain.sh run of SECS per CONFIG, back to
# back (each run starts at the tick that ended the one before). Run it
# detached, on battery, with nobody at the machine:
#   systemd-run --unit=drain-series --setenv=PATH=/run/current-system/sw/bin /root/drain-series.sh 7200 plain rails plain rails
# A CONFIG is a name, optionally name=votes: with votes, the rpmh_sleepset
# module (tools/rpmh-poke) is loaded with them for that run and removed
# after it. "nowd" in the name runs without the watchdog guard; "ecoff" in
# the name turns the EC driver's standby notifications off for that run.
# Stops when the battery reaches FLOOR percent (default 15), on mains power,
# or when /run/drain-series.stop exists. The panel is dimmed to the minimum
# between the sleeps and restored at the end.
export PATH=/run/current-system/sw/bin
secs=${1:?secs}; shift
d=$(dirname "$0"); log=/var/log/dell-drain.log
b=/sys/class/power_supply/qcom-battmgr-bat
bl=$(ls -d /sys/class/backlight/* | head -1)
say(){ echo "$(date -Is) series: $*" >> $log; sync; }
bl0=$(cat $bl/brightness)
ecp=/sys/module/dell_inspiron_3420_ec/parameters/standby_notify
ec0=$(cat $ecp 2>/dev/null)
finish(){ rmmod rpmh_sleepset 2>/dev/null; [ -n "$ec0" ] && echo $ec0 > $ecp; echo $bl0 > $bl/brightness; say "end"; }
trap finish EXIT
rm -f /run/drain-series.stop
say "start: $# runs of $secs s: $*; expected end about $(date -d "+$(( $# * (secs + 900) )) seconds" +%H:%M)"
echo 2 > $bl/brightness
attick=
for c in "$@"; do
  [ -e /run/drain-series.stop ] && { say "stop file"; break; }
  [ "$(cat $b/status)" = Discharging ] || { say "not discharging"; break; }
  [ "$(cat $b/capacity)" -ge "${FLOOR:-15}" ] || { say "battery at $(cat $b/capacity)%"; break; }
  name=${c%%=*}; votes=; [ "$c" != "$name" ] && votes=${c#*=}
  rmmod rpmh_sleepset 2>/dev/null
  if [ -n "$votes" ]; then
    insmod $d/rpmh_sleepset.ko votes="$votes" || { say "$name: insmod failed, skipped"; continue; }
  fi
  wd=; case $name in *nowd*) wd=none;; esac
  if [ -n "$ec0" ]; then case $name in *ecoff*) echo 0 > $ecp;; *) echo 1 > $ecp;; esac; fi
  ATTICK=$attick WD=$wd FLOOR=${FLOOR:-15} $d/drain.sh $secs "$name" || { say "$name: drain.sh failed"; attick=; continue; }
  attick=1
done
