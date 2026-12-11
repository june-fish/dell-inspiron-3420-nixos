#!/bin/sh
# pmic-rails.sh : run ON the laptop as root. Read-only: output voltage
# setpoints of the PMIC switchers and LDOs (pmc8180 at SPMI SID 1, pmc8180c at
# SID 5) through regmap debugfs, one register line (9 bytes) at a time.
# "pmic-rails.sh smps" prints one line with the enabled switchers only.
# The RPMh-managed SoC rails (CX, MX, EBI, MMCX, ...) are among the
# switchers; which is which shows when a corner vote changes (rail-ab.sh).
export PATH=/run/current-system/sw/bin
rd() { dd if=/sys/kernel/debug/regmap/$1/registers bs=9 skip=$(($2)) count=1 2>/dev/null | cut -c7-8; }
if [ "$1" = smps ]; then
  for sid in 0-01 0-05; do for n in 0 1 2 3 4 5 6 7 8 9; do
    b=$((0x1400 + 0x300*n)); [ "$(rd $sid $((b+0x46)))" = 80 ] || continue
    printf '%s.S%d=%d ' ${sid#0-0} $((n+1)) $((0x$(rd $sid $((b+0x43)))$(rd $sid $((b+0x42)))))
  done; done; echo; exit 0
fi
for sid in 0-01 0-05; do
  [ -e /sys/kernel/debug/regmap/$sid/registers ] || continue
  for n in 0 1 2 3 4 5 6 7 8 9; do
    b=$((0x1400 + 0x300*n))
    t=$(rd $sid $((b+4))); st=$(rd $sid $((b+5)))
    case "$t" in 00|XX|"") continue;; esac
    lb=$(rd $sid $((b+0x40))); ub=$(rd $sid $((b+0x41))); vlb=$(rd $sid $((b+0x42))); vub=$(rd $sid $((b+0x43))); mode=$(rd $sid $((b+0x45))); en=$(rd $sid $((b+0x46))); stat=$(rd $sid $((b+0x08)))
    echo "$sid S$((n+1)) type=$t/$st vset=$((0x$ub$lb)) mV valid=$((0x$vub$vlb)) mV mode=$mode en=$en status=$stat"
  done
  for n in $(seq 0 17); do
    b=$((0x4000 + 0x100*n))
    t=$(rd $sid $((b+4))); st=$(rd $sid $((b+5)))
    case "$t" in 00|XX|"") continue;; esac
    lb=$(rd $sid $((b+0x40))); ub=$(rd $sid $((b+0x41))); mode=$(rd $sid $((b+0x45))); en=$(rd $sid $((b+0x46)))
    echo "$sid L$((n+1)) type=$t/$st vset=$((0x$ub$lb)) mV mode=$mode en=$en"
  done
done
