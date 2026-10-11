{ pkgs, kernelSource }:
pkgs.runCommand "dell-usb-test-dtb" {
  nativeBuildInputs = with pkgs.buildPackages; [ python3 gcc dtc ];
} ''
  mkdir -p $out
  soc=${kernelSource}/arch/arm64/boot/dts/qcom
  python3 ${./generate-soc.py} "$soc/sc8180x.dtsi" > usb-soc.dtsi
  python3 ${./iort-irqs.py} ${./IORT.dat} > dell-smmu-irqs.dtsi
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-usb.dts} > usb-test.dts
  dtc -I dts -O dtb -o $out/sc8180xp-dell-usb.dtb usb-test.dts
  # Keep generated sources for reviewing exactly what this kernel supplies.
  cp usb-test.dts usb-soc.dtsi dell-smmu-irqs.dtsi $out/
  python3 ${./check-dtb.py} $out/sc8180xp-dell-usb.dtb ${./IORT.dat}
  # A/B diagnostic: same clock/power/interconnect/SMMU/PHY tree, but do not
  # probe the DWC3 wrapper or its xHCI child. Never modify the full test DTB.
  cp $out/sc8180xp-dell-usb.dtb $out/sc8180xp-dell-no-controller.dtb
  fdtput -t s $out/sc8180xp-dell-no-controller.dtb /soc/usb@a4f8800 status disabled
  test "$(fdtget -t s $out/sc8180xp-dell-no-controller.dtb /soc/usb@a4f8800 status)" = disabled
  test "$(fdtget -t s $out/sc8180xp-dell-usb.dtb /soc/usb@a4f8800 status)" = okay
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-controller.dtb ${./IORT.dat} no-controller
  # Isolate the shared SMMU. Keep the USB wrapper disabled, so no DMA-capable
  # USB device can start without IOMMU translation in this diagnostic variant.
  cp $out/sc8180xp-dell-no-controller.dtb $out/sc8180xp-dell-no-smmu.dtb
  fdtput -t s $out/sc8180xp-dell-no-smmu.dtb /soc/iommu@15000000 status disabled
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-smmu.dtb ${./IORT.dat} no-smmu
  # Probe no Qualcomm clock/RPMh provider. USB and SMMU are already disabled;
  # their consumers cannot safely probe with these providers disabled.
  cp $out/sc8180xp-dell-no-smmu.dtb $out/sc8180xp-dell-no-clocks.dtb
  fdtput -t s $out/sc8180xp-dell-no-clocks.dtb /soc/clock-controller@100000 status disabled
  fdtput -t s $out/sc8180xp-dell-no-clocks.dtb /soc/rsc@18200000 status disabled
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-clocks.dtb ${./IORT.dat} no-clocks
  # Same as no-smmu, but prevent the unused USB2 PHY drivers from touching
  # shared clocks/resets. GCC and RPMh remain enabled for an A/B comparison.
  cp $out/sc8180xp-dell-no-smmu.dtb $out/sc8180xp-dell-no-phys.dtb
  fdtput -t s $out/sc8180xp-dell-no-phys.dtb /soc/phy@88e4000 status disabled
  fdtput -t s $out/sc8180xp-dell-no-phys.dtb /soc/phy@88e5000 status disabled
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-phys.dtb ${./IORT.dat} no-phys
  # Restore only MP0 HS PHY. With USB wrapper and SMMU disabled, no USB DMA
  # can run; compare this directly against the two-disabled-PHY test.
  cp $out/sc8180xp-dell-no-phys.dtb $out/sc8180xp-dell-hsphy0.dtb
  fdtput -t s $out/sc8180xp-dell-hsphy0.dtb /soc/phy@88e4000 status okay
  python3 ${./check-dtb.py} $out/sc8180xp-dell-hsphy0.dtb ${./IORT.dat} hsphy0
''
