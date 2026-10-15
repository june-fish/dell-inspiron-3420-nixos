#!/usr/bin/env bash
# make.sh BASE.dtb OUT.dtb : NVMe on the firmware-trained link (test).
#
# When the firmware boots from the SSD it trains the NVMe port (PCIe 2,
# 0x70000000) at its full four lanes and leaves it in ECAM mode, which is
# what Windows uses (MCFG segment 2: ECAM 0x70000000, buses 0-1; PCI2 _CRS:
# memory 0x70200000 + 0x1df0000; _PRT INTA-D = GSI 0x2b7..0x2b4). Linux's
# qcom-pcie driver instead re-initialises the PHY and only manages two lanes.
# This variant disables pcie@1c18000 and its PHY and describes the port as a
# generic ECAM host ("snps,dw-pcie-ecam-rp", devfn 0 only: kernel patch),
# with legacy INTx (no MSI) and no clock, power-domain or PHY handling: the
# firmware state is kept (clk_ignore_unused, pd_ignore_unused).
set -euo pipefail
base=$1 out=$2
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
nix shell nixpkgs#dtc -c sh -s "$base" "$out" "$d" <<'SH'
set -e
base=$1 out=$2 d=$3
p=/soc/pcie@1c18000
imap=$(fdtget -t x "$base" $p interrupt-map | sed 's/\b\([0-9a-f]\+\)\b/0x\1/g')
dtc -q -I dtb -O dts -o "$d/base.dts" "$base"
cat "$d/base.dts" - > "$d/out.dts" <<DTS
&{$p} { status = "disabled"; };
&{/soc/phy@1c1c000} { status = "disabled"; };
/ {
	pcie-ecam@70000000 {
		compatible = "snps,dw-pcie-ecam-rp";
		device_type = "pci";
		reg = <0x0 0x70000000 0x0 0x200000>;
		bus-range = <0x0 0x1>;
		linux,pci-domain = <2>;
		#address-cells = <3>;
		#size-cells = <2>;
		ranges = <0x02000000 0x0 0x70200000 0x0 0x70200000 0x0 0x1df0000>;
		#interrupt-cells = <1>;
		interrupt-map-mask = <0x0 0x0 0x0 0x7>;
		interrupt-map = <$imap>;
		dma-coherent;
	};
};
DTS
dtc -q -I dts -O dtb -o "$out" "$d/out.dts"
fdtget -t s "$out" /pcie-ecam@70000000 compatible
fdtget -t x "$out" /pcie-ecam@70000000 interrupt-map
SH
