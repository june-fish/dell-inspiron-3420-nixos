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
''
