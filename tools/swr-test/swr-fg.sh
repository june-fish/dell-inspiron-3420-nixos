#!/run/current-system/sw/bin/bash
# swr-fg.sh: does frame generation start? Master-only test (amplifiers stay in shutdown).
export PATH=/run/current-system/sw/bin
R=/sys/kernel/debug/regmap/217:250:1:0/registers
rd(){ bash /root/swrm.sh rd "$1"; }
wr(){ bash /root/swrm.sh wr "$1" "$2"; }
echo "0d43 01" > $R; echo "0042 06" > $R; echo "0043 08" > $R
linux_init(){ # qcom_swrm_init() of 7.4, v1.3 path
  wr 0x101c 0x07; wr 0x500 1; wr 0x204 0x1ffff
  v=$(rd 0x1048); wr 0x1048 $(( (v & 0xffc1ffff) | (0x1f << 17) ))
  wr 0x1044 2; wr 0x314 7; wr 0x4 1; wr 0x4 2; wr 0x208 0xffffffff; wr 0x210 0x1ffff; wr 0x4 3
}
win_init(){ wr 0x314 3; v=$(rd 0x1048); wr 0x1048 $(( v & 0xffc1ffff )); wr 0x204 0x1c3fd; wr 0x500 1; wr 0x101c 0x10000; wr 0x1044 2; wr 0x4 1; }
st(){ echo "  $1: COMP_STATUS=$(rd 0x14) COMP_CFG=$(rd 0x4) INTR=$(rd 0x200) FRAME=$(rd 0x101c) MCP_CFG=$(rd 0x1048) BUS_CTRL=$(rd 0x1044)"; }
echo "A: reset, linux init";            wr 0x8 1; sleep 0.05; st "after reset"; linux_init; st "after init"; sleep 0.5; st "0.5 s later"
echo "B: clock off/on, linux init";     echo "0d43 00" > $R; sleep 0.2; echo "0d43 01" > $R; st "after clk toggle"; linux_init; st "after init"
echo "C: reset, windows init";          wr 0x8 1; sleep 0.05; win_init; st "after init"
echo "D: reset, linux init but COMP_CFG 1 only"; wr 0x8 1; sleep 0.05
  wr 0x101c 0x07; wr 0x500 1; wr 0x204 0x1ffff; v=$(rd 0x1048); wr 0x1048 $(( (v & 0xffc1ffff) | (0x1f << 17) )); wr 0x1044 2; wr 0x314 7; wr 0x4 1; st "after init"
  wr 0x4 2; st "COMP_CFG=2"; wr 0x4 3; st "COMP_CFG=3"
echo "E: no reset, linux init again";   linux_init; st "after init"
wr 0x8 1
