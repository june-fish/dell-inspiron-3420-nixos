#!/run/current-system/sw/bin/bash
# spk-play.sh [SCALE%] [RXVOL] [PAVOL] : quiet 440 Hz tone on each speaker in
# turn (speaker-test, one pass, about 6 s), with the amplifiers' state before,
# during and after. Defaults are very quiet: 5 % amplitude, digital -30 dB
# (54 of 0..124, 84 = 0 dB). The amplifier driver sets the analog gain to
# +12 dB whenever the amplifier powers up, so PAVOL (0..12, 1.5 dB steps,
# default 0 = lowest) is written one second into the tone.
# Run as root on the laptop, with nothing else playing.
export PATH=/run/current-system/sw/bin
scale=${1:-5} rx=${2:-54} pa=${3:-0}
c(){ amixer -q -c0 cset name="$1" "$2" || echo "FAILED: $1 = $2"; }
state(){
  echo "--- $1"
  for d in /sys/bus/soundwire/devices/sdw:*; do
    n=$(basename "$d"); r=/sys/kernel/debug/regmap/$n/registers
    echo "$n status=$(cat "$d/status" 2>/dev/null) dev_num=$(cat "$d/device_number" 2>/dev/null) rpm=$(cat "$d/power/runtime_status")"
    [ -e "$r" ] && [ "$(cat "$d/power/runtime_status")" = active ] &&
      echo "   $(grep -E '^(3000|3001|3002|3003|3004|3022|3035|311a|311b|3128|3129|312a|3145):' "$r" | tr '\n' ' ')"
  done
}
c 'SLIMBUS_0_RX Audio Mixer MultiMedia1' 1
c 'SLIM RX1 MUX' AIF1_PB; c 'SLIM RX2 MUX' AIF1_PB
c 'RX INT1_2 MUX' ZERO; c 'RX INT2_2 MUX' ZERO
c 'RX INT7_1 MIX1 INP0' RX1; c 'RX INT8_1 MIX1 INP0' RX2
c 'COMP7 Switch' 1; c 'COMP8 Switch' 1
for s in SpkrLeft SpkrRight; do
  c "$s COMP Switch" 1; c "$s BOOST Switch" 1; c "$s DAC Switch" 1; c "$s VISENSE Switch" 0
done
c 'RX7 Digital Volume' "$rx"; c 'RX8 Digital Volume' "$rx"
dmesg -C
state before
speaker-test -D plughw:0,0 -c 2 -r 48000 -t sine -f 440 -S "$scale" -l 1 > /tmp/spk-test.out 2>&1 &
p=$!
sleep 1; c "SpkrLeft PA Volume" "$pa"; c "SpkrRight PA Volume" "$pa"
sleep 1.5; state "playing (first channel)"
grep -A12 "^state" /proc/asound/card0/pcm0p/sub0/status 2>/dev/null | grep -E "state|hw_ptr|avail " | tr '\n' ' '; echo
wait $p; echo "speaker-test exit: $?"; grep -i -E "error|xrun|unable|fail" /tmp/spk-test.out | head -5
state after
echo "--- kernel messages"; dmesg | grep -v -E "audit|Rcvd master" | tail -15
