# USB device tree: resources and their sources

Notes from the USB bring-up on where the USB nodes in `usb-test/` get their
resources (clocks, interrupts, power domains, SMMU streams) and what still
depends on the firmware. They describe the first tree
(`usb-test/sc8180xp-dell-usb.dts`) as it was then; the trees layered on it
since (Type-C, NVMe, display and the rest) are listed in
[STATUS.md](../STATUS.md).
`nix build "path:$PWD#usb-test-dtb" -o result-usb-dtb` builds all the device
trees; `usb-test/check-dtb.py` checks the compiled result.

## Scope and remaining firmware dependencies

Included in the experimental tree:

- Multiport DWC3/xHCI wrapper and controller at 0x0a4f8800 / 0x0a400000.
- Two SNPS USB2 PHYs in host mode. The two QMP USB3 UNI PHYs are present but
  disabled for the post-`dellboot5` USB2-only isolation test.
- GCC/RPMh clocks, GDSC and RPMh power domain, command DB, SCM, regulator votes.
- SC8180X interconnect providers and USB bandwidth paths.
- Apps SMMU with USB SID 0x60 and the **Dell IORT's** complete context IRQ list.
- PDC wake IRQ routes from USB2._CRS. Runtime USB autosuspend and CPU idle
  remain disabled for the test; do not test system suspend yet.
- Built-in USB storage/UAS/SCSI disk, generic HID and input event support.

**This is not a fully independent cold-init board port.** Specifically:

- The external 5 V VBUS enable switch and internal hub reset wiring are not
  identified. No GPIO from a different laptop/reference board is guessed.
  Firmware must leave that power path usable. If the root hub registers but
  devices get no power, report that separately from PHY/clock probe failures.
- Parent SMPS/BOB rails remain firmware-managed. Only USB's identified LDO votes
  are described. Missing-parent/dummy-supply warnings may occur at the regulator
  layer; we do not pretend a fabricated fixed regulator controls those rails.
- The command DB location (0x85f20000, 0x20000 bytes), RSC topology and PMIC
  compatibles come from Linux SC8180X support, **not an independently confirmed
  Dell live-memory dump**. The command DB driver checks its magic before serving
  votes. `Invalid Command DB Magic` means stop and obtain the real firmware map;
  do not scan/write guessed addresses or remove dependencies to force probing.
- Enabling the SMMU and interconnects affects shared SoC state. The USB entries
  temporarily allow unmatched SMMU streams to bypass so the firmware-owned GOP
  scanout can continue. That preserves existing firmware mappings but reduces
  isolation; a complete port must describe and take over display rather than
  depend on this workaround.
- USB-C, DP alt mode, charging/role switching, native graphics, internal input,
  NVMe/UFS and wireless are still absent. No USB network adapter driver or SSH
  configuration is added in this iteration; establish host enumeration first.

## Resource provenance

The ACPI tables are the firmware's and are not in this repository; copy them
off your own machine with `tools/acpidump`. `usb-test/dell-smmu-irqs.dtsi` is
the SMMU interrupt list that `iort-irqs.py` generated from the machine's IORT.

| Resource | Source |
| --- | --- |
| USB2 MMIO 0x0a400000, GSI 0x2ae -> SPI 654 | DSDT.dsl:97930 onward, USB2._CRS |
| USB2 SID 0x60 -> SMMU 0x15000000 | IORT named component `\\_SB.USB2` |
| 128 context IRQs/order, noncoherent walks | IORT SMMUv2 node at table offset 0x30 |
| PDC wake GSI 0x207/0x21e/0x22e/0x23b/0x244/0x247 | USB2._CRS; upstream PDC routing |
| L12A 1.8 V, L16E 3.072 V, L3C 1.2 V, L9E 0.912 V, L5E 0.88 V | DSDT.dsl:50365-50445, PEP USB2 D0 |
| MP1 PHY override X1=0x40, X2=0x2c | DSDT.dsl:98210, USB2.PHYC; translated through femto-v2 tuning bindings |
| External port + internal camera path | USB2.RHUB.MP0/MP1 and board-revision scopes near DSDT.dsl:103230 |
| Clock/PHY register layouts, supply assignment, regulator models | target kernel sc8180x.dtsi, sc8180x-primus.dts and driver bindings |

`generate-soc.py` extracts an explicit dependency subset from the **target
kernel's** `sc8180x.dtsi`; it does not activate that whole SoC tree or import
another board's memory reservations. The only reserved region added is cmd-db.
The known-working baseline CPU/GIC/timer tree is included unchanged.

`iort-irqs.py` validates an IORT's checksum/mapping and generates the SMMU
IRQ override (the committed `dell-smmu-irqs.dtsi`). This matters: the dump differs from upstream in IRQ order/count,
trigger flags and coherency. `check-dtb.py` checks the final compiled DT, so an
include override cannot silently lose those corrections. Generated sources are
available in `result-usb-dtb/` for inspection. `dtc`/resource checks are not
Linux dt-schema validation or a hardware USB test.
