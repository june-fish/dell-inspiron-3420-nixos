{ pkgs, kernelSource }:
pkgs.runCommand "dell-usb-test-dtb" {
  nativeBuildInputs = with pkgs.buildPackages; [ python3 gcc dtc ];
} ''
  mkdir -p $out
  soc=${kernelSource}/arch/arm64/boot/dts/qcom
  python3 ${./generate-soc.py} "$soc/sc8180x.dtsi" > usb-soc.dtsi
  cp ${./dell-smmu-irqs.dtsi} dell-smmu-irqs.dtsi
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-usb.dts} > usb-test.dts
  dtc -I dts -O dtb -o $out/sc8180xp-dell-usb.dtb usb-test.dts
  # Keep generated sources for reviewing exactly what this kernel supplies.
  # without cpp's line markers: they name the kernel source's store path,
# which would make the whole source a runtime dependency of the trees
sed '/^# [0-9]/d' usb-test.dts > $out/usb-test.dts
cp usb-soc.dtsi dell-smmu-irqs.dtsi $out/
  python3 ${./check-dtb.py} $out/sc8180xp-dell-usb.dtb ${./dell-smmu-irqs.dtsi}
  # A/B diagnostic: same clock/power/interconnect/SMMU/PHY tree, but do not
  # probe the DWC3 wrapper or its xHCI child. Never modify the full test DTB.
  cp $out/sc8180xp-dell-usb.dtb $out/sc8180xp-dell-no-controller.dtb
  fdtput -t s $out/sc8180xp-dell-no-controller.dtb /soc/usb@a4f8800 status disabled
  test "$(fdtget -t s $out/sc8180xp-dell-no-controller.dtb /soc/usb@a4f8800 status)" = disabled
  test "$(fdtget -t s $out/sc8180xp-dell-usb.dtb /soc/usb@a4f8800 status)" = okay
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-controller.dtb ${./dell-smmu-irqs.dtsi} no-controller
  # Isolate the shared SMMU. Keep the USB wrapper disabled, so no DMA-capable
  # USB device can start without IOMMU translation in this diagnostic variant.
  cp $out/sc8180xp-dell-no-controller.dtb $out/sc8180xp-dell-no-smmu.dtb
  fdtput -t s $out/sc8180xp-dell-no-smmu.dtb /soc/iommu@15000000 status disabled
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-smmu.dtb ${./dell-smmu-irqs.dtsi} no-smmu
  # Probe no Qualcomm clock/RPMh provider. USB and SMMU are already disabled;
  # their consumers cannot safely probe with these providers disabled.
  cp $out/sc8180xp-dell-no-smmu.dtb $out/sc8180xp-dell-no-clocks.dtb
  fdtput -t s $out/sc8180xp-dell-no-clocks.dtb /soc/clock-controller@100000 status disabled
  fdtput -t s $out/sc8180xp-dell-no-clocks.dtb /soc/rsc@18200000 status disabled
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-clocks.dtb ${./dell-smmu-irqs.dtsi} no-clocks
  # Same as no-smmu, but prevent the unused USB2 PHY drivers from touching
  # shared clocks/resets. GCC and RPMh remain enabled for an A/B comparison.
  cp $out/sc8180xp-dell-no-smmu.dtb $out/sc8180xp-dell-no-phys.dtb
  fdtput -t s $out/sc8180xp-dell-no-phys.dtb /soc/phy@88e4000 status disabled
  fdtput -t s $out/sc8180xp-dell-no-phys.dtb /soc/phy@88e5000 status disabled
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-phys.dtb ${./dell-smmu-irqs.dtsi} no-phys
  # Restore only MP0 HS PHY. With USB wrapper and SMMU disabled, no USB DMA
  # can run; compare this directly against the two-disabled-PHY test.
  cp $out/sc8180xp-dell-no-phys.dtb $out/sc8180xp-dell-hsphy0.dtb
  fdtput -t s $out/sc8180xp-dell-hsphy0.dtb /soc/phy@88e4000 status okay
  python3 ${./check-dtb.py} $out/sc8180xp-dell-hsphy0.dtb ${./dell-smmu-irqs.dtsi} hsphy0
  # dellboot14 showed no-phys still blacking out, so neither HS PHY is the
  # cause. What no-clocks (which survived) really suppressed was every consumer
  # of GCC/RPMh -- including the interconnect providers, which all need
  # apps_bcm_voter under the RSC. When the last provider probes,
  # icc_sync_state() zeroes every node's init_avg/init_peak and re-applies the
  # aggregate, dropping the boot-time NoC bandwidth votes. Nothing in this DT
  # describes the display, so no driver re-requests the firmware's scanout
  # bandwidth. Disable every interconnect provider: for_each_available_child_of_node()
  # skips disabled nodes, so providers_count falls to zero and sync never runs.
  # This is an isolation test, not a usable configuration.
  cp $out/sc8180xp-dell-no-phys.dtb $out/sc8180xp-dell-no-icc.dtb
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000; do
    fdtput -t s $out/sc8180xp-dell-no-icc.dtb "$node" status disabled
  done
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-icc.dtb ${./dell-smmu-irqs.dtsi} no-icc
  # The other half of the GCC/RPMh split. GCC needs rpmhcc CXO and the
  # rpmhpd CX power domain, so RPMh cannot be disabled on its own; only the
  # reverse split is expressible. Keep the RSC, drop GCC.
  cp $out/sc8180xp-dell-no-phys.dtb $out/sc8180xp-dell-rpmh-only.dtb
  fdtput -t s $out/sc8180xp-dell-rpmh-only.dtb /soc/clock-controller@100000 status disabled
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rpmh-only.dtb ${./dell-smmu-irqs.dtsi} rpmh-only
  # dellboot15 ruled the interconnect out too, so look at what else syncs at
  # the end of init. rpmhpd clamps every domain to its highest corner until
  # sync_state; rpmhpd_sync_state() then sets state_synced and re-aggregates,
  # dropping any domain nobody enabled to corner 0. Nothing here claims CX/MX
  # for the display, so the firmware's scanout rails collapse. pd_ignore_unused
  # does not cover this: it only suppresses genpd_power_off_unused().
  # rpmhpd's only consumer in this tree is GCC, so drop that link and GCC still
  # probes with rpmhcc, the RPMh regulators and the BCM voter all present.
  cp $out/sc8180xp-dell-no-phys.dtb $out/sc8180xp-dell-no-rpmhpd.dtb
  fdtput -t s $out/sc8180xp-dell-no-rpmhpd.dtb /soc/rsc@18200000/power-controller status disabled
  fdtput -d $out/sc8180xp-dell-no-rpmhpd.dtb /soc/clock-controller@100000 power-domains
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-rpmhpd.dtb ${./dell-smmu-irqs.dtsi} no-rpmhpd
  # signal-19:36 ruled GCC out: rpmh-only (GCC disabled, so no GDSCs exist at
  # all) still blacks out. Across every run the discriminator is apps_rsc
  # itself -- disabled in the two surviving configurations, enabled in all nine
  # failing ones -- and rpmhpd inside it is already excluded. Keep the RSC node
  # but disable every child, so the only thing left running is the rpmh-rsc
  # core driver taking the RSC over from firmware. Differs from no-clocks by
  # exactly that one thing.
  cp $out/sc8180xp-dell-no-phys.dtb $out/sc8180xp-dell-rsc-bare.dtb
  for child in bcm-voter clock-controller power-controller regulators-0 regulators-1 regulators-2; do
    fdtput -t s $out/sc8180xp-dell-rsc-bare.dtb /soc/rsc@18200000/$child status disabled
  done
  fdtput -d $out/sc8180xp-dell-rsc-bare.dtb /soc/clock-controller@100000 power-domains
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rsc-bare.dtb ${./dell-smmu-irqs.dtsi} rsc-bare
  # The other half: keep the RSC core, rpmhcc, rpmhpd and the BCM voter, drop
  # only the PMIC regulators. Their constraints are fixed min==max, so the
  # driver applies those votes at probe; if one of those rails feeds the panel
  # that is enough to explain the blackout.
  cp $out/sc8180xp-dell-no-phys.dtb $out/sc8180xp-dell-no-rpmh-reg.dtb
  for child in regulators-0 regulators-1 regulators-2; do
    fdtput -t s $out/sc8180xp-dell-no-rpmh-reg.dtb /soc/rsc@18200000/$child status disabled
  done
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-rpmh-reg.dtb ${./dell-smmu-irqs.dtsi} no-rpmh-reg
  # dellboot20: rsc-bare reaches userspace, so the rpmh-rsc core driver is
  # harmless and the killer is one of the RSC's children. no-rpmh-reg still
  # blacks out, so it is not the PMIC regulators; no-rpmhpd still blacks out,
  # so it is not the power domains. Intersecting the failing sets leaves
  # rpmhcc and the BCM voter. Test each by adding exactly one child back to
  # the surviving rsc-bare tree, which is a positive test rather than another
  # subtraction.
  for child in cc bcm; do
    cp $out/sc8180xp-dell-rsc-bare.dtb $out/sc8180xp-dell-rsc-$child-only.dtb
  done
  fdtput -t s $out/sc8180xp-dell-rsc-cc-only.dtb /soc/rsc@18200000/clock-controller status okay
  fdtput -t s $out/sc8180xp-dell-rsc-bcm-only.dtb /soc/rsc@18200000/bcm-voter status okay
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rsc-cc-only.dtb ${./dell-smmu-irqs.dtsi} rsc-cc-only
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rsc-bcm-only.dtb ${./dell-smmu-irqs.dtsi} rsc-bcm-only
  # dellboot21: rsc-cc-only reaches userspace, rsc-bcm-only does not. The BCM
  # voter alone is sufficient to kill the machine, and it is present in every
  # failing run and absent from every surviving one. Its probe is inert, but
  # qcom_icc_bcm_voter_commit() calls rpmh_invalidate() and then writes back
  # only the votes Linux knows about -- wiping whatever firmware left in the
  # RPMh sleep/wake TCS to keep the live display up.
  #
  # Does the voter need an interconnect consumer to do that? no-icc said no,
  # but that tree had everything else enabled too. Retest it cleanly: the
  # voter with no provider that could ever ask it to commit.
  cp $out/sc8180xp-dell-rsc-bcm-only.dtb $out/sc8180xp-dell-rsc-bcm-noicc.dtb
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000; do
    fdtput -t s $out/sc8180xp-dell-rsc-bcm-noicc.dtb "$node" status disabled
  done
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rsc-bcm-noicc.dtb ${./dell-smmu-irqs.dtsi} rsc-bcm-noicc
  # And the point of the exercise: the real USB2 host tree with the one thing
  # that kills the display removed. Interconnect is a bandwidth optimisation,
  # not a functional requirement, so drop the providers, the voter, and the
  # controller's interconnects property so it does not wait for them.
  cp $out/sc8180xp-dell-usb.dtb $out/sc8180xp-dell-usb-noicc.dtb
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000; do
    fdtput -t s $out/sc8180xp-dell-usb-noicc.dtb "$node" status disabled
  done
  fdtput -t s $out/sc8180xp-dell-usb-noicc.dtb /soc/rsc@18200000/bcm-voter status disabled
  fdtput -d $out/sc8180xp-dell-usb-noicc.dtb /soc/usb@a4f8800 interconnects
  fdtput -d $out/sc8180xp-dell-usb-noicc.dtb /soc/usb@a4f8800 interconnect-names
  python3 ${./check-dtb.py} $out/sc8180xp-dell-usb-noicc.dtb ${./dell-smmu-irqs.dtsi} usb-noicc
  # dellboot22: rsc-bcm-noicc reaches userspace, so the BCM voter is harmless
  # without a provider to make it commit -- it needs interconnect. But
  # usb-noicc blacks out with both the voter and the providers gone, so there
  # is a SECOND, independent cause. Subtracting the survivors
  # (rsc-bare, rsc-cc-only, rsc-bcm-noicc) from the failures that have no
  # working voter path (no-icc, usb-noicc) leaves rpmhpd and the regulators.
  # Test each additively from the surviving rsc-bare tree.
  for child in pd reg; do
    cp $out/sc8180xp-dell-rsc-bare.dtb $out/sc8180xp-dell-rsc-$child-only.dtb
  done
  fdtput -t s $out/sc8180xp-dell-rsc-pd-only.dtb /soc/rsc@18200000/power-controller status okay
  for r in regulators-0 regulators-1 regulators-2; do
    fdtput -t s $out/sc8180xp-dell-rsc-reg-only.dtb /soc/rsc@18200000/$r status okay
  done
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rsc-pd-only.dtb ${./dell-smmu-irqs.dtsi} rsc-pd-only
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rsc-reg-only.dtb ${./dell-smmu-irqs.dtsi} rsc-reg-only
  # rpmhpd is the likelier of the two: rpmhpd_sync_state() re-aggregates every
  # domain nobody enabled down to corner 0, which is exactly the shape of
  # "firmware's votes get dropped". If that is the second cause, this is the
  # working USB configuration: the real host tree with both causes removed.
  cp $out/sc8180xp-dell-usb-noicc.dtb $out/sc8180xp-dell-usb-lean.dtb
  fdtput -t s $out/sc8180xp-dell-usb-lean.dtb /soc/rsc@18200000/power-controller status disabled
  fdtput -d $out/sc8180xp-dell-usb-lean.dtb /soc/clock-controller@100000 power-domains
  python3 ${./check-dtb.py} $out/sc8180xp-dell-usb-lean.dtb ${./dell-smmu-irqs.dtsi} usb-lean
  # usb-lean works: display alive, xHCI up, userspace reached, root hub
  # enumerated. What is left is an SMMU translation fault on the USB stream
  # (SID 0x60). Take the SMMU out of the DMA path entirely so the controller
  # uses direct DMA, and see whether enumeration completes.
  cp $out/sc8180xp-dell-usb-lean.dtb $out/sc8180xp-dell-usb-lean-nosmmu.dtb
  fdtput -t s $out/sc8180xp-dell-usb-lean-nosmmu.dtb /soc/iommu@15000000 status disabled
  fdtput -d $out/sc8180xp-dell-usb-lean-nosmmu.dtb /soc/usb@a4f8800/usb@a400000 iommus
  python3 ${./check-dtb.py} $out/sc8180xp-dell-usb-lean-nosmmu.dtb ${./dell-smmu-irqs.dtsi} usb-lean-nosmmu
  # Type-C ports as USB2-only hosts on top of the working USB-A recipe
  # (usb-lean-nosmmu): no interconnect providers, no BCM voter, no rpmhpd, no
  # SMMU. Built from its own source so every earlier variant stays unchanged.
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-usbc.dts} > usbc.dts
  c=$out/sc8180xp-dell-usbc.dtb
  dtc -I dts -O dtb -o $c usbc.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  # The USB-A half must be byte-for-byte the tested recipe.
  for prop in status dr_mode maximum-speed; do
    test "$(fdtget -t s $c /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)" = \
         "$(fdtget -t s $out/sc8180xp-dell-usb-lean-nosmmu.dtb /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)"
  done
  test "$(fdtget -t s $c /soc/usb@a6f8800 status)" = okay
  test "$(fdtget -t s $c /soc/usb@a8f8800 status)" = okay
  test "$(fdtget -t s $c /soc/usb@a6f8800/usb@a600000 phy-names)" = usb2-phy
  # usbc plus the NVMe-side PCIe port, on top of the same recipe
  # (usb-lean-nosmmu): no interconnect providers, no BCM voter, no rpmhpd, no
  # SMMU. Built from its own source so every earlier variant stays unchanged.
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-pcie.dts} > pcie.dts
  c=$out/sc8180xp-dell-pcie.dtb
  dtc -I dts -O dtb -o $c pcie.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  # The USB-A half must be byte-for-byte the tested recipe.
  for prop in status dr_mode maximum-speed; do
    test "$(fdtget -t s $c /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)" = \
         "$(fdtget -t s $out/sc8180xp-dell-usb-lean-nosmmu.dtb /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)"
  done
  test "$(fdtget -t s $c /soc/usb@a6f8800 status)" = okay
  test "$(fdtget -t s $c /soc/usb@a8f8800 status)" = okay
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/pcie@1c18000 status)" = okay
  test "$(fdtget -t s $c /soc/phy@1c1c000 status)" = okay
  # pcie plus the internal keyboard (i2c-hid on QUP wrapper 0, engine 7)
  # (usb-lean-nosmmu): no interconnect providers, no BCM voter, no rpmhpd, no
  # SMMU. Built from its own source so every earlier variant stays unchanged.
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./kbd/sc8180xp-dell-kbd.dts} > kbd.dts
  c=$out/sc8180xp-dell-kbd.dtb
  dtc -I dts -O dtb -o $c kbd.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  # The USB-A half must be byte-for-byte the tested recipe.
  for prop in status dr_mode maximum-speed; do
    test "$(fdtget -t s $c /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)" = \
         "$(fdtget -t s $out/sc8180xp-dell-usb-lean-nosmmu.dtb /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)"
  done
  test "$(fdtget -t s $c /soc/usb@a6f8800 status)" = okay
  test "$(fdtget -t s $c /soc/usb@a8f8800 status)" = okay
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/pcie@1c18000 status)" = okay
  test "$(fdtget -t s $c /soc/phy@1c1c000 status)" = okay
  test "$(fdtget -t s $c /soc/geniqup@8c0000/i2c@89c000 status)" = okay
  ! fdtget $c /soc/geniqup@8c0000/i2c@89c000 interconnects 2>/dev/null
  # pcie plus PCIe port 0 (WLAN)
  # (usb-lean-nosmmu): no interconnect providers, no BCM voter, no rpmhpd, no
  # SMMU. Built from its own source so every earlier variant stays unchanged.
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-wifi.dts} > wifi.dts
  c=$out/sc8180xp-dell-wifi.dtb
  dtc -I dts -O dtb -o $c wifi.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  # The USB-A half must be byte-for-byte the tested recipe.
  for prop in status dr_mode maximum-speed; do
    test "$(fdtget -t s $c /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)" = \
         "$(fdtget -t s $out/sc8180xp-dell-usb-lean-nosmmu.dtb /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)"
  done
  test "$(fdtget -t s $c /soc/usb@a6f8800 status)" = okay
  test "$(fdtget -t s $c /soc/usb@a8f8800 status)" = okay
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/pcie@1c18000 status)" = okay
  test "$(fdtget -t s $c /soc/phy@1c1c000 status)" = okay
  test "$(fdtget -t s $c /soc/pcie@1c00000 status)" = okay
  ! fdtget $c /soc/pcie@1c00000 iommu-map 2>/dev/null
  # everything so far plus the Adreno 680 as a render-only device
  # (usb-lean-nosmmu): no interconnect providers, no BCM voter, no rpmhpd, no
  # SMMU. Built from its own source so every earlier variant stays unchanged.
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-gpu.dts} > gpu.dts
  c=$out/sc8180xp-dell-gpu.dtb
  dtc -I dts -O dtb -o $c gpu.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  # The USB-A half must be byte-for-byte the tested recipe.
  for prop in status dr_mode maximum-speed; do
    test "$(fdtget -t s $c /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)" = \
         "$(fdtget -t s $out/sc8180xp-dell-usb-lean-nosmmu.dtb /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)"
  done
  test "$(fdtget -t s $c /soc/usb@a6f8800 status)" = okay
  test "$(fdtget -t s $c /soc/usb@a8f8800 status)" = okay
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/pcie@1c18000 status)" = okay
  test "$(fdtget -t s $c /soc/phy@1c1c000 status)" = okay
  test "$(fdtget -t s $c /soc/pcie@1c00000 status)" = okay
  ! fdtget $c /soc/pcie@1c00000 iommu-map 2>/dev/null
  test "$(fdtget -t s $c /soc/gpu@2c00000 status)" = okay
  test "$(fdtget -t s $c /soc/iommu@2ca0000 status)" = okay
  ! fdtget $c /soc/gpu@2c00000 interconnects 2>/dev/null
  test "$(fdtget -t s $out/sc8180xp-dell-kbd.dtb /soc/iommu@2ca0000 status)" = disabled
  # GPU tree plus cpufreq and the lid switch
  # (usb-lean-nosmmu): no interconnect providers, no BCM voter, no rpmhpd, no
  # SMMU. Built from its own source so every earlier variant stays unchanged.
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-hw.dts} > hw.dts
  c=$out/sc8180xp-dell-hw.dtb
  dtc -I dts -O dtb -o $c hw.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  # The USB-A half must be byte-for-byte the tested recipe.
  for prop in status dr_mode maximum-speed; do
    test "$(fdtget -t s $c /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)" = \
         "$(fdtget -t s $out/sc8180xp-dell-usb-lean-nosmmu.dtb /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)"
  done
  test "$(fdtget -t s $c /soc/usb@a6f8800 status)" = okay
  test "$(fdtget -t s $c /soc/usb@a8f8800 status)" = okay
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/pcie@1c18000 status)" = okay
  test "$(fdtget -t s $c /soc/phy@1c1c000 status)" = okay
  test "$(fdtget -t s $c /soc/pcie@1c00000 status)" = okay
  ! fdtget $c /soc/pcie@1c00000 iommu-map 2>/dev/null
  test "$(fdtget -t s $c /soc/gpu@2c00000 status)" = okay
  test "$(fdtget -t s $c /soc/iommu@2ca0000 status)" = okay
  ! fdtget $c /soc/gpu@2c00000 interconnects 2>/dev/null
  test "$(fdtget -t s $c /soc/cpufreq@18323000 status)" = okay
  test "$(fdtget -t s $out/sc8180xp-dell-gpu.dtb /soc/cpufreq@18323000 status)" = disabled
  # hw tree plus SMMU pass-through streams and Bluetooth
  # (usb-lean-nosmmu): no interconnect providers, no BCM voter, no rpmhpd, no
  # SMMU. Built from its own source so every earlier variant stays unchanged.
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-bt.dts} > bt.dts
  c=$out/sc8180xp-dell-bt.dtb
  dtc -I dts -O dtb -o $c bt.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  # The USB-A half must be byte-for-byte the tested recipe.
  for prop in status dr_mode maximum-speed; do
    test "$(fdtget -t s $c /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)" = \
         "$(fdtget -t s $out/sc8180xp-dell-usb-lean-nosmmu.dtb /soc/usb@a4f8800/usb@a400000 $prop 2>/dev/null || echo okay)"
  done
  test "$(fdtget -t s $c /soc/usb@a6f8800 status)" = okay
  test "$(fdtget -t s $c /soc/usb@a8f8800 status)" = okay
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/pcie@1c18000 status)" = okay
  test "$(fdtget -t s $c /soc/phy@1c1c000 status)" = okay
  test "$(fdtget -t s $c /soc/pcie@1c00000 status)" = okay
  ! fdtget $c /soc/pcie@1c00000 iommu-map 2>/dev/null
  test "$(fdtget -t s $c /soc/gpu@2c00000 status)" = okay
  test "$(fdtget -t s $c /soc/iommu@2ca0000 status)" = okay
  ! fdtget $c /soc/gpu@2c00000 interconnects 2>/dev/null
  test "$(fdtget -t s $c /soc/smmu-passthrough@15000000 compatible)" = linux,qcom-fw-smmu-passthrough
  ! fdtget $c /soc/geniqup@cc0000 iommus 2>/dev/null
  # bt tree plus the SPMI PMICs: power key, RTC, PMIC GPIOs, LPG backlight.
  # (Same strip list as bt; see usb-test/pmic/sc8180xp-dell-pmic.dts.)
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./pmic/sc8180xp-dell-pmic.dts} > pmic.dts
  c=$out/sc8180xp-dell-pmic.dtb
  dtc -I dts -O dtb -o $c pmic.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/spmi@c440000 status)" = okay
  ! fdtget $c /backlight phandle 2>/dev/null
  ! fdtget -l $c /thermal-zones 2>/dev/null
  test "$(fdtget -t s $out/sc8180xp-dell-bt.dtb /soc/spmi@c440000 status)" = disabled
  # Read-only first step: everything but the backlight node.
  cp $c $out/sc8180xp-dell-pmic-nobl.dtb
  fdtput -t s $out/sc8180xp-dell-pmic-nobl.dtb /backlight status disabled
  # ADSP trees. Same recipe as the bt block with ONE difference in the
  # second tree: rpmhpd
  # (/soc/rsc@18200000/power-controller) stays enabled, because qcom_q6v5_pas
  # refuses to probe the ADSP without its "cx" power domain. That is only
  # safe with pd_ignore_unused on the kernel command line and the local
  # rpmhpd patch (16100e532301). GCC's power-domains is still deleted, so the
  # ADSP is rpmhpd's only consumer.
  for t in adsp-probe adsp adsp-idle adsp-cluster; do
    ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
      -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
      ${./adsp}/sc8180xp-dell-$t.dts > $t.dts
    c=$out/sc8180xp-dell-$t.dtb
    dtc -I dts -O dtb -o $c $t.dts
    for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
                /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
                /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
                /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
                /soc/iommu@15000000; do
      fdtput -t s $c "$node" status disabled
    done
    fdtput -d $c /soc/clock-controller@100000 power-domains
    for u in a4f8800 a6f8800 a8f8800; do
      fdtput -d $c /soc/usb@$u interconnects
      fdtput -d $c /soc/usb@$u interconnect-names
    done
    fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
    fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
    fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
    fdtput -d $c /soc/pcie@1c18000 interconnects
    fdtput -d $c /soc/pcie@1c18000 interconnect-names
    fdtput -d $c /soc/pcie@1c18000 iommu-map
    test "$(fdtget -t s $c /smp2p-lpass status)" = okay
    test "$(fdtget -t s $c /soc/mailbox@17c00000 status)" = okay
    test "$(fdtget -t s $c /soc/smmu-passthrough@15000000 compatible)" = linux,qcom-fw-smmu-passthrough
  done
  # CPU idle test: the ADSP tree plus CPU-level idle states.
  c=$out/sc8180xp-dell-adsp-idle.dtb
  test "$(fdtget -t s $c /cpus/idle-states/cpu-sleep-0-0 compatible)" = arm,idle-state
  fdtget $c /cpus/cpu@0 cpu-idle-states >/dev/null
  fdtget $c /cpus/cpu@700 cpu-idle-states >/dev/null
  ! fdtget $c /cpus/cpu@0 power-domains 2>/dev/null
  # Cluster idle test: PSCI power domains, cluster APSS-off state, apps_rsc
  # in the cluster domain.
  c=$out/sc8180xp-dell-adsp-cluster.dtb
  fdtget $c /psci/power-domain-cpu-cluster0 domain-idle-states >/dev/null
  fdtget $c /cpus/cpu@700 power-domains >/dev/null
  fdtget $c /soc/rsc@18200000 power-domains >/dev/null
  test "$(fdtget -t i $c /soc/rsc@18200000 qcom,tcs-config)" = "2 2 0 3 1 3 3 0"
  test "$(fdtget -t x $c /cpus/domain-idle-states/cluster-sleep-0 arm,psci-suspend-param)" = 41000044
  # The probe tree must not be able to start or vote for anything.
  c=$out/sc8180xp-dell-adsp-probe.dtb
  fdtput -t s $c /soc/rsc@18200000/power-controller status disabled
  test "$(fdtget -t s $c /soc/remoteproc@17300000 status)" = disabled
  test "$(fdtget -t s $c /soc/power-management@c300000 status)" = disabled
  # The full tree: ADSP on, rpmhpd left enabled (no status property upstream).
  c=$out/sc8180xp-dell-adsp.dtb
  ! fdtget -t s $c /soc/rsc@18200000/power-controller status 2>/dev/null
  test "$(fdtget -t s $c /soc/remoteproc@17300000 status)" = okay
  test "$(fdtget -t x $c /reserved-memory/adsp-region@90800000 reg)" = "0 90800000 0 1c00000"
  # Earlier trees are unchanged by the generator patch: the new nodes are off.
  test "$(fdtget -t s $out/sc8180xp-dell-bt.dtb /smp2p-lpass status)" = disabled
  test "$(fdtget -t s $out/sc8180xp-dell-bt.dtb /soc/mailbox@17c00000 status)" = disabled
  # PMIC tree plus tsens and CPU thermal zones.
  # (Same strip list as bt; see usb-test/pmic/sc8180xp-dell-pmic.dts.)
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-thermal.dts} > thermal.dts
  c=$out/sc8180xp-dell-thermal.dtb
  dtc -I dts -O dtb -o $c thermal.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/spmi@c440000 status)" = okay
  ! fdtget $c /backlight phandle 2>/dev/null
  test "$(fdtget -t s $c /soc/thermal-sensor@c263000 status)" = okay
  test "$(fdtget -t s $out/sc8180xp-dell-bt.dtb /soc/spmi@c440000 status)" = disabled
  # Diagnostic: Bluetooth UART as a plain tty.
  # (Same strip list as bt; see usb-test/pmic/sc8180xp-dell-pmic.dts.)
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-btuart.dts} > btuart.dts
  c=$out/sc8180xp-dell-btuart.dtb
  dtc -I dts -O dtb -o $c btuart.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/spmi@c440000 status)" = okay
  ! fdtget $c /backlight phandle 2>/dev/null
  test "$(fdtget -t s $c /soc/geniqup@cc0000/serial@c8c000 status)" = okay
  ! fdtget -l $c /soc/geniqup@cc0000/serial@c8c000 | grep -q bluetooth
  # Test: Bluetooth with its ACPI LDO rails voted (L7A, L9A, L11C).
  # (Same strip list as bt; see usb-test/pmic/sc8180xp-dell-pmic.dts.)
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-btrails.dts} > btrails.dts
  c=$out/sc8180xp-dell-btrails.dtb
  dtc -I dts -O dtb -o $c btrails.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/spmi@c440000 status)" = okay
  ! fdtget $c /backlight phandle 2>/dev/null
  test "$(fdtget -t s $c /soc/geniqup@cc0000/serial@c8c000 status)" = okay
  fdtget -l $c /soc/geniqup@cc0000/serial@c8c000 | grep -q bluetooth
  test "$(fdtget -t s $c /soc/rsc@18200000/regulators-0/ldo7 regulator-name)" = bt-l7a
  test "$(fdtget -t s $c /soc/rsc@18200000/regulators-1/ldo11 regulator-name)" = bt-l11c
  test "$(fdtget -t s $c /soc/geniqup@cc0000/serial@c8c000/bluetooth compatible)" = qcom,wcn3998-bt
  ! fdtget $c /qca6390-pmu compatible 2>/dev/null
  # Thermal tree plus the APSS watchdog.
  # (Same strip list as bt; see usb-test/pmic/sc8180xp-dell-pmic.dts.)
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-wdt.dts} > wdt.dts
  c=$out/sc8180xp-dell-wdt.dtb
  dtc -I dts -O dtb -o $c wdt.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/spmi@c440000 status)" = okay
  ! fdtget $c /backlight phandle 2>/dev/null
  test "$(fdtget -t s $c /soc/watchdog@17c10000 compatible)" = "qcom,apss-wdt-sc8180x qcom,kpss-wdt"
  # Thermal tree with the power key enabled.
  # (Same strip list as bt; see usb-test/pmic/sc8180xp-dell-pmic.dts.)
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-pwrkey.dts} > pwrkey.dts
  c=$out/sc8180xp-dell-pwrkey.dtb
  dtc -I dts -O dtb -o $c pwrkey.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/spmi@c440000 status)" = okay
  ! fdtget $c /backlight phandle 2>/dev/null
  test "$(fdtget -t s $c /soc/spmi@c440000/pmic@0/pon@800/pwrkey status)" = okay
  # Thermal tree plus SuperSpeed on the usb_sec Type-C controller.
  # (Same strip list as bt; see usb-test/pmic/sc8180xp-dell-pmic.dts.)
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-usbss.dts} > usbss.dts
  c=$out/sc8180xp-dell-usbss.dtb
  dtc -I dts -O dtb -o $c usbss.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/spmi@c440000 status)" = okay
  ! fdtget $c /backlight phandle 2>/dev/null
  test "$(fdtget -t s $c /soc/phy@88ed000 status)" = okay
  # Same, reversed orientation.
  # (Same strip list as bt; see usb-test/pmic/sc8180xp-dell-pmic.dts.)
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./sc8180xp-dell-usbss-rev.dts} > usbss-rev.dts
  c=$out/sc8180xp-dell-usbss-rev.dtb
  dtc -I dts -O dtb -o $c usbss-rev.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/rsc@18200000/power-controller /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $c /soc/spmi@c440000 status)" = okay
  ! fdtget $c /backlight phandle 2>/dev/null
  test "$(fdtget -t s $c /soc/phy@88ed000 status)" = okay
  # Audio trees, on top
  # of the adsp tree. Same recipe as the adsp block: every interconnect
  # provider, the BCM voter and iommu@15000000 disabled, rpmhpd LEFT ENABLED
  # (the ADSP needs its "cx" domain), GCC's power-domains deleted.
  # generate-soc.py needs no change: sc8180x.dtsi has no audio nodes, the
  # audio sources write theirs out.
  for t in audio-apr audio-dsp audio-codec audio; do
    ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
      -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
      ${./audio}/sc8180xp-dell-$t.dts > $t.dts
    c=$out/sc8180xp-dell-$t.dtb
    dtc -I dts -O dtb -o $c $t.dts
    for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
                /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
                /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
                /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
                /soc/iommu@15000000; do
      fdtput -t s $c "$node" status disabled
    done
    fdtput -d $c /soc/clock-controller@100000 power-domains
    for u in a4f8800 a6f8800 a8f8800; do
      fdtput -d $c /soc/usb@$u interconnects
      fdtput -d $c /soc/usb@$u interconnect-names
    done
    fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
    fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
    fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
    fdtput -d $c /soc/pcie@1c18000 interconnects
    fdtput -d $c /soc/pcie@1c18000 interconnect-names
    fdtput -d $c /soc/pcie@1c18000 iommu-map
    test "$(fdtget -t s $c /soc/remoteproc@17300000 status)" = okay
    test "$(fdtget -t s $c /soc/iommu@15000000 status)" = disabled
    test "$(fdtget -t s $c /soc/remoteproc@17300000/glink-edge/apr compatible)" = qcom,apr-v2
  done
  apr=/soc/remoteproc@17300000/glink-edge/apr
  pt=/soc/smmu-passthrough@15000000
  # Stage 1: no sound card, no DMA-capable audio device, pass-through list
  # untouched (three QUP entries = 9 cells).
  c=$out/sc8180xp-dell-audio-apr.dtb
  ! fdtget $c /sound compatible 2>/dev/null
  ! fdtget $c $apr/service@7/dais iommus 2>/dev/null
  ! fdtget $c /soc/slim-ngd@171c0000 compatible 2>/dev/null
  test "$(fdtget -t x $c $pt qcom,streams | wc -w)" = 9
  # Stage 2: stub card; q6asm-dais keeps its "iommus" (parsed by the driver
  # for the SID index only, the IOMMU node is disabled) and 0x1b21 is passed
  # through. No SLIMbus yet.
  c=$out/sc8180xp-dell-audio-dsp.dtb
  test "$(fdtget -t x $c $apr/service@7/dais iommus | cut -d' ' -f2-)" = "1b21 0"
  fdtget -t x $c $pt qcom,streams | grep -q '1b21 0 3'
  test "$(fdtget -t x $c $pt qcom,streams | wc -w)" = 12
  test "$(fdtget -t s $c /audio-codec-stub compatible)" = linux,spdif-dit
  ! fdtget $c /soc/slim-ngd@171c0000 compatible 2>/dev/null
  # Stages 3 and 4: SLIMbus BAM and NGD without iommus, all twelve
  # \_SB.ADSP.SLM1.ADCM streams passed through (3 QUP + 12 = 45 cells).
  for t in audio-codec audio; do
    c=$out/sc8180xp-dell-$t.dtb
    ! fdtget $c /soc/dma-controller@17184000 iommus 2>/dev/null
    ! fdtget $c /soc/slim-ngd@171c0000 iommus 2>/dev/null
    test "$(fdtget -t x $c $pt qcom,streams | wc -w)" = 45
    for sid in 1b21 1b46 1b4d 1b4e 1b4f 1b50 1b51 1b53 1b58 1b5c 1b5d 1b5e; do
      fdtget -t x $c $pt qcom,streams | grep -q "$sid 0 3"
    done
    ! fdtget $c /audio-codec-stub compatible 2>/dev/null
    test "$(fdtget -t s $c /soc/slim-ngd@171c0000/slim@1/codec@1,0 compatible)" = slim217,250
  done
  sw=/soc/slim-ngd@171c0000/slim@1/codec@1,0/soundwire@c85
  test "$(fdtget -t s $out/sc8180xp-dell-audio-codec.dtb $sw status)" = disabled
  test "$(fdtget -t s $out/sc8180xp-dell-audio.dtb $sw status)" = okay
  # The adsp tree itself is unchanged by any of this.
  ! fdtget $out/sc8180xp-dell-adsp.dtb $apr compatible 2>/dev/null
  # Display trees. usb-soc.dtsi is untouched; the display SoC nodes come from a
  # second slicer whose output only these two board files include.
  # Same strip list as the thermal tree (no interconnect, BCM voter, rpmhpd,
  # apps SMMU). The display nodes need no fdtput: the board files delete their
  # iommus / interconnects / rpmhpd power-domains themselves, and the tests
  # below make sure none comes back with a kernel update.
  python3 ${./display/generate-display-soc.py} "$soc/sc8180x.dtsi" > display-soc.dtsi
  cp display-soc.dtsi $out/
  d=/soc/display-subsystem@ae00000
  # adsp-display is the display on top of the ADSP tree; like the ADSP tree it
  # keeps rpmhpd (the ADSP's "cx" power domain) enabled.
  for t in dispcc display adsp-display; do
    ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
      -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
      ${./display}/sc8180xp-dell-$t.dts > $t.dts
    c=$out/sc8180xp-dell-$t.dtb
    dtc -I dts -O dtb -o $c $t.dts
    for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
                /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
                /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
                /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
                /soc/iommu@15000000; do
      fdtput -t s $c "$node" status disabled
    done
    [ $t = adsp-display ] || fdtput -t s $c /soc/rsc@18200000/power-controller status disabled
    fdtput -d $c /soc/clock-controller@100000 power-domains
    for u in a4f8800 a6f8800 a8f8800; do
      fdtput -d $c /soc/usb@$u interconnects
      fdtput -d $c /soc/usb@$u interconnect-names
    done
    fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
    fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
    fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
    fdtput -d $c /soc/pcie@1c18000 interconnects
    fdtput -d $c /soc/pcie@1c18000 interconnect-names
    fdtput -d $c /soc/pcie@1c18000 iommu-map
    test "$(fdtget -t s $c /soc/spmi@c440000 status)" = okay
    test "$(fdtget -t s $c /soc/thermal-sensor@c263000 status)" = okay
    # Nothing in the display path may wait for rpmhpd, the apps SMMU or an
    # interconnect provider (all disabled above: it would never probe).
    for n in $d/display-controller@ae01000 $d/displayport-controller@ae9a000 \
             /soc/phy@aec2a00 /soc/clock-controller@af00000; do
      ! fdtget $c $n power-domains 2>/dev/null
      ! fdtget $c $n iommus 2>/dev/null
      ! fdtget $c $n interconnects 2>/dev/null
    done
    test "$(fdtget -t s $c /soc/clock-controller@af00000 status)" = okay
    # No DSI, no Type-C DisplayPort, and the DPU's only output is INTF_5 (eDP).
    ! fdtget -l $c $d | grep -q 'dsi\|displayport-controller@ae9[08]000'
    test "$(fdtget -l $c $d/display-controller@ae01000/ports)" = port@5
  done
  # Stage 1: the clock controller and nothing else.
  c=$out/sc8180xp-dell-dispcc.dtb
  test "$(fdtget -t s $c $d status)" = disabled
  test "$(fdtget -t s $c /soc/phy@aec2a00 status)" = disabled
  test "$(fdtget -t s $c /soc/clock-controller@af00000 clock-names)" = bi_tcxo
  ! fdtget $c /backlight phandle 2>/dev/null
  # Stage 2: MDSS + DPU + eDP + panel.
  c=$out/sc8180xp-dell-display.dtb
  ! fdtget $c $d iommus 2>/dev/null
  ! fdtget $c $d interconnects 2>/dev/null
  test "$(fdtget -t s $c $d status)" = okay
  test "$(fdtget -t s $c $d/displayport-controller@ae9a000 status)" = okay
  test "$(fdtget -t s $c /soc/phy@aec2a00 status)" = okay
  test "$(fdtget -t s $c $d/displayport-controller@ae9a000/aux-bus/panel compatible)" = edp-panel
  test "$(fdtget -t u $c $d/displayport-controller@ae9a000/ports/port@1/endpoint data-lanes)" = "0 1"
  test "$(fdtget -t s $c /regulator-edp-3p3 regulator-name)" = VREG_LCM_3V3
  fdtget $c /backlight phandle >/dev/null
  # Display on the ADSP tree: the display as in stage 2, the ADSP as in the
  # ADSP tree.
  c=$out/sc8180xp-dell-adsp-display.dtb
  test "$(fdtget -t s $c $d status)" = okay
  test "$(fdtget -t s $c $d/displayport-controller@ae9a000/aux-bus/panel compatible)" = edp-panel
  test "$(fdtget -t s $c /soc/remoteproc@17300000 status)" = okay
  ! fdtget -t s $c /soc/rsc@18200000/power-controller status 2>/dev/null
  test "$(fdtget -t s $c /soc/smmu-passthrough@15000000 compatible)" = linux,qcom-fw-smmu-passthrough
  test "$(fdtget -t s $out/sc8180xp-dell-display.dtb /soc/rsc@18200000/power-controller status)" = disabled
  # Type-C done properly (SuperSpeed with orientation, DisplayPort alt mode),
  # on the ADSP + display tree. Built against the "typec" SoC slices, which
  # go in ./typec and are found before the default ones.
  mkdir -p typec
  python3 ${./generate-soc.py} "$soc/sc8180x.dtsi" typec > typec/usb-soc.dtsi
  python3 ${./display/generate-display-soc.py} "$soc/sc8180x.dtsi" typec > typec/display-soc.dtsi
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I typec -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./display}/sc8180xp-dell-typec.dts > typec.dts
  c=$out/sc8180xp-dell-typec.dtb
  dtc -I dts -O dtb -o $c typec.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  ${pkgs.buildPackages.gcc}/bin/${pkgs.stdenv.cc.targetPrefix}gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I typec -I . -I ${./.} -I "$soc" -I ${kernelSource}/include \
    ${./display}/sc8180xp-dell-typec-audio.dts > typec-audio.dts
  c=$out/sc8180xp-dell-typec-audio.dtb
  dtc -I dts -O dtb -o $c typec-audio.dts
  for node in /interconnect-mc-virt /interconnect-camnoc-virt /interconnect-qup-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@1740000 \
              /soc/interconnect@9680000 /soc/rsc@18200000/bcm-voter \
              /soc/iommu@15000000; do
    fdtput -t s $c "$node" status disabled
  done
  fdtput -d $c /soc/clock-controller@100000 power-domains
  for u in a4f8800 a6f8800 a8f8800; do
    fdtput -d $c /soc/usb@$u interconnects
    fdtput -d $c /soc/usb@$u interconnect-names
  done
  fdtput -d $c /soc/usb@a4f8800/usb@a400000 iommus
  fdtput -d $c /soc/usb@a6f8800/usb@a600000 iommus
  fdtput -d $c /soc/usb@a8f8800/usb@a800000 iommus
  fdtput -d $c /soc/pcie@1c18000 interconnects
  fdtput -d $c /soc/pcie@1c18000 interconnect-names
  fdtput -d $c /soc/pcie@1c18000 iommu-map
  test "$(fdtget -t s $out/sc8180xp-dell-typec-audio.dtb /soc/slim-ngd@171c0000/slim@1/codec@1,0 compatible)" = slim217,250
  test "$(fdtget -t s $out/sc8180xp-dell-typec-audio.dtb /soc/phy@88ed000 status)" = okay
  # Speaker amplifiers: WSA8815 with unique ID 3 on codec GPIO 2 and ID 4 on
  # codec GPIO 1 (measured), fed from L14E.
  sw=/soc/slim-ngd@171c0000/slim@1/codec@1,0/soundwire@c85
  test "$(fdtget -t s $c $sw status)" = okay
  test "$(fdtget -t s $c $sw/speaker@0,3 compatible)" = sdw10217211000
  test "$(fdtget -t x $c $sw/speaker@0,3 powerdown-gpios | cut -d' ' -f2-)" = "2 1"
  test "$(fdtget -t x $c $sw/speaker@0,4 powerdown-gpios | cut -d' ' -f2-)" = "1 1"
  test "$(fdtget -t u $c /soc/rsc@18200000/regulators-2/ldo14 regulator-min-microvolt)" = 1800000
  ! fdtget $c /soc/rsc@18200000/regulators-2/ldo14 regulator-initial-mode 2>/dev/null
  fdtget -t s $c /sound/slim-dai-link/codec sound-dai >/dev/null
  cp typec/usb-soc.dtsi $out/usb-soc-typec.dtsi
  cp typec/display-soc.dtsi $out/display-soc-typec.dtsi
  test "$(fdtget -t s $c /soc/remoteproc@17300000 status)" = okay
  test "$(fdtget -t s $c /soc/phy@88e8000 status)" = okay
  test "$(fdtget -t s $c /soc/phy@88ed000 status)" = okay
  test "$(fdtget -t s $c $d/displayport-controller@ae90000 status)" = okay
  test "$(fdtget -t s $c $d/displayport-controller@ae98000 status)" = okay
  ! fdtget $c $d/displayport-controller@ae98000 power-domains 2>/dev/null
  test "$(fdtget -t s $c /usbsec-sbu-mux compatible)" = "pericom,pi3usb102 gpio-sbu-mux"
  fdtget $c /pmic-glink/connector@1/ports/port@2/endpoint remote-endpoint >/dev/null
  ! fdtget $c /soc/usb@a8f8800 qcom,select-utmi-as-pipe-clk 2>/dev/null
  fdtget -t s $c /soc/clock-controller@af00000 clock-names | grep -q dptx1_phy_pll_link_clk
  # Existing trees contain no display node at all.
  ! fdtget $out/sc8180xp-dell-thermal.dtb /soc/clock-controller@af00000 status 2>/dev/null
  # The installed system's tree: typec-audio with the NVMe on the link the
  # firmware trained at x4 (tools/pcie-ecam/make.sh explains; kernel patch
  # "snps,dw-pcie-ecam-rp"). Only valid when the firmware booted from or
  # read the SSD, which is how the installed system always starts.
  c=$out/sc8180xp-dell-ssd.dtb
  imap=$(fdtget -t x $out/sc8180xp-dell-typec-audio.dtb /soc/pcie@1c18000 interrupt-map | sed 's/\b\([0-9a-f]\+\)\b/0x\1/g')
  dtc -q -I dtb -O dts -o ssd.dts $out/sc8180xp-dell-typec-audio.dtb
  cat >> ssd.dts <<DTS
&{/soc/pcie@1c18000} { status = "disabled"; };
&{/soc/phy@1c1c000} { status = "disabled"; };
&{/soc/rsc@18200000/regulators-1} {
	vreg_l6c_sd: ldo6 {
		regulator-name = "vreg_l6c_sdc2_io";
		regulator-min-microvolt = <1800000>;
		regulator-max-microvolt = <2960000>;
		regulator-initial-mode = <3>;
	};
};
&{/soc/rsc@18200000/regulators-2} {
	vreg_l17e_sd: ldo17 {
		regulator-name = "vreg_l17e_sdc2";
		regulator-min-microvolt = <2960000>;
		regulator-max-microvolt = <2960000>;
		regulator-initial-mode = <3>;
	};
};
&{/soc} {
	/* microSD (ACPI SDC2, QCOM2466): node from sm8150.dtsi without the CX
	 * power domain / OPP table. Rails from PEP0: L17E 2.96 V (card), L6C
	 * 2.952/1.8 V (I/O). Card detect TLMM 96, active low. Stream 0x6a0 is
	 * in a firmware bypass SMR. */
	mmc@8804000 {
		compatible = "qcom,sm8150-sdhci", "qcom,sdhci-msm-v5";
		reg = <0x0 0x08804000 0x0 0x1000>;
		interrupts-extended = <&{/interrupt-controller@17a00000} 0 204 4>,
				      <&{/interrupt-controller@17a00000} 0 222 4>;
		interrupt-names = "hc_irq", "pwr_irq";
		clocks = <&{/soc/clock-controller@100000} 142>,
			 <&{/soc/clock-controller@100000} 143>,
			 <&{/soc/rsc@18200000/clock-controller} 0>;
		clock-names = "iface", "core", "xo";
		qcom,dll-config = <0x0007642c>;
		qcom,ddr-config = <0x80040868>;
		bus-width = <4>;
		cd-gpios = <&{/soc/pinctrl@3100000} 96 1>;
		vmmc-supply = <&vreg_l17e_sd>;
		vqmmc-supply = <&vreg_l6c_sd>;
		no-sdio;
		no-mmc;
		status = "okay";
	};
};
/ {
	cpus {
		/* upstream's PSCI topology (sc8180x.dtsi, values verbatim): two
		 * core states, and a cluster domain whose deepest state is the
		 * whole-SoC one ("platform.DRIPS" in the ACPI _LPI tables: core C4
		 * 0x40000004 + cluster D4 0x40 + system 0xa300 + level ID
		 * 0x01000000). The level ID makes these OS-initiated requests:
		 * the firmware rejects them in platform-coordinated mode, and
		 * without the level ID it accepts them there but only powers the
		 * cores down (the RSC's sleep and wake votes are never applied).
		 * So: OS-initiated mode, which needs /psci to be "arm,psci-1.0"
		 * (cpuidle-psci-domain binds to nothing older; with 0.2 the
		 * domains have no provider and apps_rsc below never probes).
		 * While the system runs, one core always keeps the broadcast
		 * timer (there is no memory-mapped timer in this tree) and stays
		 * out of local-timer-stop states, so the cluster states are
		 * entered in s2idle only. Keep it that way: rpmh-rsc applies the
		 * sleep-set votes when the cluster goes down, and those assume
		 * suspended devices. */
		idle-states {
			entry-method = "psci";
			little_cpu_sleep_0: cpu-sleep-0-0 {
				compatible = "arm,idle-state";
				arm,psci-suspend-param = <0x40000004>;
				entry-latency-us = <355>;
				exit-latency-us = <909>;
				min-residency-us = <3934>;
				local-timer-stop;
			};
			big_cpu_sleep_0: cpu-sleep-1-0 {
				compatible = "arm,idle-state";
				arm,psci-suspend-param = <0x40000004>;
				entry-latency-us = <2411>;
				exit-latency-us = <1461>;
				min-residency-us = <4488>;
				local-timer-stop;
			};
		};
		domain-idle-states {
			cluster_sleep_apss_off: cluster-sleep-0 {
				compatible = "domain-idle-state";
				arm,psci-suspend-param = <0x41000044>;
				entry-latency-us = <3300>;
				exit-latency-us = <3300>;
				min-residency-us = <6000>;
			};
			cluster_sleep_aoss_sleep: cluster-sleep-1 {
				compatible = "domain-idle-state";
				arm,psci-suspend-param = <0x4100a344>;
				entry-latency-us = <3263>;
				exit-latency-us = <6562>;
				min-residency-us = <9987>;
			};
		};
	};
};
&{/psci} {
	compatible = "arm,psci-1.0";
	cpu_pd0: power-domain-cpu0 { #power-domain-cells = <0>; power-domains = <&cluster_pd>; domain-idle-states = <&little_cpu_sleep_0>; };
	cpu_pd1: power-domain-cpu1 { #power-domain-cells = <0>; power-domains = <&cluster_pd>; domain-idle-states = <&little_cpu_sleep_0>; };
	cpu_pd2: power-domain-cpu2 { #power-domain-cells = <0>; power-domains = <&cluster_pd>; domain-idle-states = <&little_cpu_sleep_0>; };
	cpu_pd3: power-domain-cpu3 { #power-domain-cells = <0>; power-domains = <&cluster_pd>; domain-idle-states = <&little_cpu_sleep_0>; };
	cpu_pd4: power-domain-cpu4 { #power-domain-cells = <0>; power-domains = <&cluster_pd>; domain-idle-states = <&big_cpu_sleep_0>; };
	cpu_pd5: power-domain-cpu5 { #power-domain-cells = <0>; power-domains = <&cluster_pd>; domain-idle-states = <&big_cpu_sleep_0>; };
	cpu_pd6: power-domain-cpu6 { #power-domain-cells = <0>; power-domains = <&cluster_pd>; domain-idle-states = <&big_cpu_sleep_0>; };
	cpu_pd7: power-domain-cpu7 { #power-domain-cells = <0>; power-domains = <&cluster_pd>; domain-idle-states = <&big_cpu_sleep_0>; };
	cluster_pd: power-domain-cpu-cluster0 {
		#power-domain-cells = <0>;
		domain-idle-states = <&cluster_sleep_apss_off &cluster_sleep_aoss_sleep>;
	};
};
&{/cpus/cpu@0} { power-domains = <&cpu_pd0>; power-domain-names = "psci"; };
&{/cpus/cpu@100} { power-domains = <&cpu_pd1>; power-domain-names = "psci"; };
&{/cpus/cpu@200} { power-domains = <&cpu_pd2>; power-domain-names = "psci"; };
&{/cpus/cpu@300} { power-domains = <&cpu_pd3>; power-domain-names = "psci"; };
&{/cpus/cpu@400} { power-domains = <&cpu_pd4>; power-domain-names = "psci"; };
&{/cpus/cpu@500} { power-domains = <&cpu_pd5>; power-domain-names = "psci"; };
&{/cpus/cpu@600} { power-domains = <&cpu_pd6>; power-domain-names = "psci"; };
&{/cpus/cpu@700} { power-domains = <&cpu_pd7>; power-domain-names = "psci"; };
/* rpmh-rsc writes the sleep and wake votes when the cluster domain goes down.
 * This DRV has eight TCSes of 16 commands (DRV_PRNT_CHLD_CONFIG reads
 * 0x800c8104). Upstream's sc8180x.dtsi uses four of them, one each for the
 * sleep and the wake set, and the sleep set does not fit once more than 16
 * resources differ between sleep and wake: the flush fails and the cluster
 * state is never entered. Three and three, as sm8150.dtsi has it.
 * (ACTIVE_TCS 2, SLEEP_TCS 0, WAKE_TCS 1, CONTROL_TCS 3) */
&{/soc/rsc@18200000} {
	power-domains = <&cluster_pd>;
	qcom,tcs-config = <2 2>, <0 3>, <1 3>, <3 0>;
};
/* The PMIC arbiter's interrupt (GIC SPI 481) is PDC pin 1. Through the PDC
 * the RTC alarm and the power key can wake the SoC from its sleep state. */
&{/soc/spmi@c440000} {
	/delete-property/ interrupts;
	interrupts-extended = <&{/soc/interrupt-controller@b220000} 1 4>;
};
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
		/* as upstream pcie2; used once the interconnect providers run */
		/* tag 3 (QCOM_ICC_TAG_ACTIVE_ONLY): nothing asks for bus
		 * bandwidth on the link's behalf at suspend, and a vote in the
		 * sleep set too (tag 0) keeps the DDR and bus BCMs up while the
		 * SoC sleeps */
		interconnects = <&{/soc/interconnect@1700000} 13 3 &{/interconnect-mc-virt} 1 3>,
				<&{/soc/interconnect@9680000} 0 3 &{/soc/interconnect@1500000} 15 3>;
		interconnect-names = "pcie-mem", "cpu-pcie";
	};
};
DTS
  # CPU DDR/L3 bandwidth votes, OSM L3, LLCC (usb-test/cpubw, 2026-10-26).
  cat ${./cpubw}/sc8180xp-dell-cpubw.dtsi >> ssd.dts
  # PMIC ADCs, die temperature alarms and thermal zones (usb-test/pmic-adc).
  cat ${./pmic-adc}/sc8180xp-dell-pmic-adc.dtsi >> ssd.dts
  # Melfas MELF0410 touchscreen on i2c1 (usb-test/touch, ACPI \_SB.TSC1).
  cat ${./touch}/sc8180xp-dell-touch.dtsi >> ssd.dts
  # Embedded controller on its own I2C bus (usb-test/ec, ACPI \_SB.IC10).
  cat ${./ec}/sc8180xp-dell-ec.dtsi >> ssd.dts
  dtc -q -I dts -O dtb -o $c ssd.dts
  test "$(fdtget -t s $c /soc/geniqup@8c0000/i2c@884000 status)" = okay
  ! fdtget $c /soc/geniqup@8c0000/i2c@884000 interconnects 2>/dev/null
  test "$(fdtget -t x $c /soc/geniqup@8c0000/i2c@884000/touchscreen@34 reg)" = 34
  test "$(fdtget -t s $c /soc/geniqup@ac0000/i2c@a84000 compatible)" = qcom,geni-i2c
  test "$(fdtget -t s $c /soc/geniqup@ac0000/i2c@a84000/embedded-controller@70 compatible)" = dell,inspiron-14-3420-ec
  ! fdtget $c /soc/geniqup@ac0000 iommus 2>/dev/null
  fdtget -t x $c /soc/smmu-passthrough@15000000 qcom,streams | grep -q "603 0 3"
  # LDO4_C: exactly 3.300 V or the AOP never answers (see the touch dtsi).
  test "$(fdtget -t i $c /soc/rsc@18200000/regulators-1/ldo4 regulator-min-microvolt)" = 3300000
  test "$(fdtget -t i $c /soc/rsc@18200000/regulators-1/ldo4 regulator-max-microvolt)" = 3300000
  test "$(fdtget -t s $c /soc/spmi@c440000/pmic@4/temp-alarm@2400 status)" = okay
  fdtget $c /thermal-zones/pmc8180c-thermal thermal-sensors >/dev/null
  fdtget -t s $c /soc/interconnect@18321000 compatible | grep -q qcom,sc8180x-osm-l3
  test "$(fdtget -t s $c /soc/system-cache-controller@9200000 compatible)" = qcom,sc8180x-llcc
  fdtget $c /cpus/cpu@400 interconnects >/dev/null
  fdtget $c /cpus/cpu@0 operating-points-v2 >/dev/null
  # Interconnect providers: eight of the ten boot (qup-virt and mmss_noc,
  # 1740000, hang) and with them Linux's bus votes drop to the minimum:
  # 3.60 -> 3.20 W idle on battery (2026-10-17). The ECAM NVMe host votes
  # for its own path (kernel patch); display, USB, Wi-Fi unaffected.
  for node in /interconnect-mc-virt /interconnect-camnoc-virt \
              /soc/interconnect@1500000 /soc/interconnect@1620000 /soc/interconnect@16e0000 \
              /soc/interconnect@1700000 /soc/interconnect@1720000 /soc/interconnect@9680000 \
              /soc/rsc@18200000/bcm-voter; do
    fdtput -t s $c "$node" status okay
  done
  test "$(fdtget -t s $c /soc/interconnect@1740000 status)" = disabled
  test "$(fdtget -t s $c /interconnect-qup-virt status)" = disabled
  test "$(fdtget -t s $c /pcie-ecam@70000000 compatible)" = snps,dw-pcie-ecam-rp
  test "$(fdtget -t s $c /soc/pcie@1c18000 status)" = disabled
  test "$(fdtget -t s $c /psci compatible)" = arm,psci-1.0
  fdtget $c /cpus/cpu@700 power-domains >/dev/null
  fdtget $c /soc/rsc@18200000 power-domains >/dev/null
  test "$(fdtget -t i $c /soc/rsc@18200000 qcom,tcs-config)" = "2 2 0 3 1 3 3 0"
  test "$(fdtget -t x $c /cpus/domain-idle-states/cluster-sleep-1 arm,psci-suspend-param)" = 4100a344
  test "$(fdtget -t x $c /soc/spmi@c440000 interrupts-extended | cut -d' ' -f2-)" = "1 4"
  test "$(fdtget -t s $c /soc/mmc@8804000 compatible)" = "qcom,sm8150-sdhci qcom,sdhci-msm-v5"
  fdtget -t x $c /pcie-ecam@70000000 interrupt-map | grep -q " 297 4 "
''
