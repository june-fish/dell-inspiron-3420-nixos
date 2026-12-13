#!/run/current-system/sw/bin/bash
# swr-knob.sh LABEL AMPBITS(0a|0c|0e) TRIES [codec "reg val" pairs...]  env: FRAME NOPING COMPSEQ(win|linux) NORESET
export PATH=/run/current-system/sw/bin
R=/sys/kernel/debug/regmap/217:250:1:0/registers
rd(){ bash /root/swrm.sh rd "$1"; }
wr(){ bash /root/swrm.sh wr "$1" "$2"; }
label=$1 amp=$2 tries=$3; shift 3
systemctl stop dell-wsa-power 2>/dev/null
echo "0042 06" > $R
ok=0; res=""
for _ in $(seq 1 "$tries"); do
  echo "0043 08" > $R; sleep 0.3
  for kv in "$@"; do echo "$kv" > $R; done
  [ -z "$NORESET" ] && { wr 0x8 1; sleep 0.02; }
  wr 0x314 "${RETRY:-3}"
  v=$(rd 0x1048); wr 0x1048 $(( (v & 0xffc1ffff) | (${NOPING:-0} << 17) ))
  wr 0x204 0x1c3fd
  wr 0x500 1
  wr 0x101c "${FRAME:-0x10000}"
  wr 0x1044 2
  if [ "$COMPSEQ" = linux ]; then wr 0x4 1; wr 0x4 2; wr 0x208 0xffffffff; wr 0x4 3; else wr 0x4 1; fi
  sleep 0.2
  echo "0043 $amp" > $R
  sleep 1.5
  s1=$(rd 0x1090); e1=$(rd 0x538); e2=$(rd 0x540); sleep 1; s2=$(rd 0x1090); i=$(rd 0x200)
  res="$res [$s1 $e1 $e2 -> $s2 i=$i]"
  case "$s2" in 0x00000004|0x00000014|0x00000010) ok=$((ok+1));; esac
done
echo "$label amp=$amp ok=$ok/$tries$res"
