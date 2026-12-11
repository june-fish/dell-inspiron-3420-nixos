#!/run/current-system/sw/bin/bash
# swrm.sh rd ADDR | wr ADDR VAL : SoundWire master registers through the codec AHB bridge (one registers read per rd)
export PATH=/run/current-system/sw/bin
R=/sys/kernel/debug/regmap/217:250:1:0/registers
le(){ v=$1; printf "%02x %02x %02x %02x" $((v&255)) $(((v>>8)&255)) $(((v>>16)&255)) $(((v>>24)&255)); }
case $1 in
rd) a=$(le $(($2))); set -- $a; echo "0c8d $1" > $R; echo "0c8e $2" > $R; echo "0c8f $3" > $R; echo "0c90 $4" > $R
    grep -E "^0c9[1-4]:" $R | awk '{b[NR]=$2} END{print "0x" b[4] b[3] b[2] b[1]}';;
wr) a=$(le $(($2))); d=$(le $(($3))); set -- $d; echo "0c85 $1" > $R; echo "0c86 $2" > $R; echo "0c87 $3" > $R; echo "0c88 $4" > $R
    set -- $a; echo "0c89 $1" > $R; echo "0c8a $2" > $R; echo "0c8b $3" > $R; echo "0c8c $4" > $R;;
esac
