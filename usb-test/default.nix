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
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-icc.dtb ${./IORT.dat} no-icc
  # The other half of the GCC/RPMh split. GCC needs rpmhcc CXO and the
  # rpmhpd CX power domain, so RPMh cannot be disabled on its own; only the
  # reverse split is expressible. Keep the RSC, drop GCC.
  cp $out/sc8180xp-dell-no-phys.dtb $out/sc8180xp-dell-rpmh-only.dtb
  fdtput -t s $out/sc8180xp-dell-rpmh-only.dtb /soc/clock-controller@100000 status disabled
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rpmh-only.dtb ${./IORT.dat} rpmh-only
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
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-rpmhpd.dtb ${./IORT.dat} no-rpmhpd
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
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rsc-bare.dtb ${./IORT.dat} rsc-bare
  # The other half: keep the RSC core, rpmhcc, rpmhpd and the BCM voter, drop
  # only the PMIC regulators. Their constraints are fixed min==max, so the
  # driver applies those votes at probe; if one of those rails feeds the panel
  # that is enough to explain the blackout.
  cp $out/sc8180xp-dell-no-phys.dtb $out/sc8180xp-dell-no-rpmh-reg.dtb
  for child in regulators-0 regulators-1 regulators-2; do
    fdtput -t s $out/sc8180xp-dell-no-rpmh-reg.dtb /soc/rsc@18200000/$child status disabled
  done
  python3 ${./check-dtb.py} $out/sc8180xp-dell-no-rpmh-reg.dtb ${./IORT.dat} no-rpmh-reg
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
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rsc-cc-only.dtb ${./IORT.dat} rsc-cc-only
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rsc-bcm-only.dtb ${./IORT.dat} rsc-bcm-only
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
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rsc-bcm-noicc.dtb ${./IORT.dat} rsc-bcm-noicc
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
  python3 ${./check-dtb.py} $out/sc8180xp-dell-usb-noicc.dtb ${./IORT.dat} usb-noicc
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
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rsc-pd-only.dtb ${./IORT.dat} rsc-pd-only
  python3 ${./check-dtb.py} $out/sc8180xp-dell-rsc-reg-only.dtb ${./IORT.dat} rsc-reg-only
  # rpmhpd is the likelier of the two: rpmhpd_sync_state() re-aggregates every
  # domain nobody enabled down to corner 0, which is exactly the shape of
  # "firmware's votes get dropped". If that is the second cause, this is the
  # working USB configuration: the real host tree with both causes removed.
  cp $out/sc8180xp-dell-usb-noicc.dtb $out/sc8180xp-dell-usb-lean.dtb
  fdtput -t s $out/sc8180xp-dell-usb-lean.dtb /soc/rsc@18200000/power-controller status disabled
  fdtput -d $out/sc8180xp-dell-usb-lean.dtb /soc/clock-controller@100000 power-domains
  python3 ${./check-dtb.py} $out/sc8180xp-dell-usb-lean.dtb ${./IORT.dat} usb-lean
  # usb-lean works: display alive, xHCI up, userspace reached, root hub
  # enumerated. What is left is an SMMU translation fault on the USB stream
  # (SID 0x60). Take the SMMU out of the DMA path entirely so the controller
  # uses direct DMA, and see whether enumeration completes.
  cp $out/sc8180xp-dell-usb-lean.dtb $out/sc8180xp-dell-usb-lean-nosmmu.dtb
  fdtput -t s $out/sc8180xp-dell-usb-lean-nosmmu.dtb /soc/iommu@15000000 status disabled
  fdtput -d $out/sc8180xp-dell-usb-lean-nosmmu.dtb /soc/usb@a4f8800/usb@a400000 iommus
  python3 ${./check-dtb.py} $out/sc8180xp-dell-usb-lean-nosmmu.dtb ${./IORT.dat} usb-lean-nosmmu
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
  for t in adsp-probe adsp; do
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
''
