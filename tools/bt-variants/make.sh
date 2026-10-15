#!/usr/bin/env bash
# make.sh BASE.dtb OUTDIR : Bluetooth rail test trees from a built tree.
# Each variant = base + the three ACPI BTH0 LDOs (L7A 1.8 V, L9A 1.304 V,
# L11C 3.312 V, always-on) + uart13 enabled (QCA6390 BT node from the bt
# layer) + ONE of the BTH0 SMPS rails at Windows' voltage.
set -euo pipefail
base=$1 out=$2; mkdir -p "$out"
nix shell nixpkgs#dtc -c dtc -q -I dtb -O dts -o "$out/base.dts" "$base"
for v in none s5a s6c s7c; do
  smps=""
  case $v in
    s5a) smps='&{/soc/rsc@18200000/regulators-0} { smps5 { regulator-name = "bt-s5a"; regulator-min-microvolt = <1950000>; regulator-max-microvolt = <1950000>; regulator-always-on; }; };' ;;
    s6c) smps='&{/soc/rsc@18200000/regulators-1} { smps6 { regulator-name = "bt-s6c"; regulator-min-microvolt = <1350000>; regulator-max-microvolt = <1350000>; regulator-always-on; }; };' ;;
    s7c) smps='&{/soc/rsc@18200000/regulators-1} { smps7 { regulator-name = "bt-s7c"; regulator-min-microvolt = <950000>; regulator-max-microvolt = <950000>; regulator-always-on; }; };' ;;
  esac
  { cat "$out/base.dts"; cat <<DTS
&{/soc/rsc@18200000/regulators-0} {
	ldo7 { regulator-name = "bt-l7a"; regulator-min-microvolt = <1800000>; regulator-max-microvolt = <1800000>; regulator-initial-mode = <3>; regulator-always-on; };
	ldo9 { regulator-name = "bt-l9a"; regulator-min-microvolt = <1304000>; regulator-max-microvolt = <1304000>; regulator-initial-mode = <3>; regulator-always-on; };
};
&{/soc/rsc@18200000/regulators-1} {
	ldo11 { regulator-name = "bt-l11c"; regulator-min-microvolt = <3312000>; regulator-max-microvolt = <3312000>; regulator-initial-mode = <3>; regulator-always-on; };
};
&{/soc/geniqup@cc0000/serial@c8c000} { status = "okay"; };
$smps
DTS
  } > "$out/bt-$v.dts"
  nix shell nixpkgs#dtc -c dtc -q -I dts -O dtb -o "$out/bt-$v.dtb" "$out/bt-$v.dts"
  echo "$out/bt-$v.dtb"
done
