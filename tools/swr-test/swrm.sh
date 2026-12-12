#!/run/current-system/sw/bin/bash
# swrm.sh rd ADDR | wr ADDR VAL : SoundWire master registers through the codec AHB bridge (one registers read per rd)
export PATH=/run/current-system/sw/bin
R=/sys/kernel/debug/regmap/217:250:1:0/registers
le(){ v=$1; printf "%02x %02x %02x %02x" $((v&255)) $(((v>>8)&255)) $(((v>>16)&255)) $(((v>>24)&255)); }
case $1 in
rd) read -r a0 a1 a2 a3 <<<"$(le $(($2)))"; echo "0c8d $a0" > $R; echo "0c8e $a1" > $R; echo "0c8f $a2" > $R; echo "0c90 $a3" > $R
    grep -E "^0c9[1-4]:" $R | awk '{b[NR]=$2} END{print "0x" b[4] b[3] b[2] b[1]}';;
wr) read -r a0 a1 a2 a3 <<<"$(le $(($2)))"; read -r d0 d1 d2 d3 <<<"$(le $(($3)))"
    echo "0c85 $d0" > $R; echo "0c86 $d1" > $R; echo "0c87 $d2" > $R; echo "0c88 $d3" > $R
    echo "0c89 $a0" > $R; echo "0c8a $a1" > $R; echo "0c8b $a2" > $R; echo "0c8c $a3" > $R;;
esac
