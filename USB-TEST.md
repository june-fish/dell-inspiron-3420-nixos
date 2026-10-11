# Experimental Dell USB-A bring-up

The baseline DT remains unchanged and the first/default GRUB entry still uses
it. The **new USB entries are untested on hardware**. They enable the USB2
ACPI device (the multiport controller, not “USB 2.0 only”). Start with the
USB diagnostics entry, not the normal NixOS boot entry.

## Build and test

```sh
cd /home/user/Documents/code/dellimg
# Fast independent test: compile the USB DT and check its resources.
nix build "path:$PWD#usb-test-dtb" --out-link result-usb-dtb -L
# Rebuild the kernel/initrd/ISO for actual hardware testing.
nix build "path:$PWD" -L
```

The path flake includes untracked `usb-test/` files and the modified Linux
submodule. No commits/staging of your work are done by these scripts.
The normal Git flake workflow needs all referenced new files tracked.

1. Use spare boot media and keep the previous working ISO available.
2. Connect a simple USB keyboard or expendable flash drive to the laptop's
   **USB-A port**, preferably before firmware boot. A standards-compliant hub
   can allow both boot media and keyboard on the same port. Avoid devices with
   valuable mounted data; this is a DMA/power bring-up test.
3. Record the screen and select **Dell: EXPERIMENTAL USB-A host diagnostics**.
4. Kernel/PHY/SMMU drivers are built in. The initramfs waits 15 seconds for
   enumeration, then displays USB IDs, input devices, block devices, IOMMU
   groups, deferred probes and relevant messages before the full boot log.
5. Look for `xhci-hcd`, a USB root hub, then your device's vendor/product IDs.
   Registration of `usb-storage`/`usbhid` alone is NOT enumeration.
6. If that succeeds, reboot into **EXPERIMENTAL USB-A initramfs shell** to test
   keyboard input. The internal laptop keyboard is not enabled here.
7. Only after enumeration succeeds, try **EXPERIMENTAL USB-A normal NixOS boot**.
   This skips the probe and lets the normal initrd find the installation media.
   Boot media must be accessible on the newly enabled controller; USB-C is not.

The default USB diagnostic entry now retains `keep_bootcon`, as the short
`dellboot3.mp4` recording blacked out after early messages without a visible
panic. This is only an observability change: if USB initialization powers off
the display, `keep_bootcon` cannot turn it back on. A separate USB entry without
`keep_bootcon` is retained for comparison, but cannot be selected if the GRUB
keyboard does not work. The initramfs probe writes directly to `/dev/tty1` for
readability; the baseline entry keeps its known-working configuration.

## Scope and remaining firmware dependencies

Included in the experimental tree:

- Multiport DWC3/xHCI wrapper and controller at 0x0a4f8800 / 0x0a400000.
- Two SNPS USB2 PHYs and two QMP USB3 UNI PHYs, host mode.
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
- Enabling the SMMU and interconnects affects shared SoC state. If the screen
  freezes/goes blank, retry the baseline entry and report the last visible line.
  The absence of native display support makes firmware framebuffer continuity
  dependent on preserving its firmware mappings.
- USB-C, DP alt mode, charging/role switching, native graphics, internal input,
  NVMe/UFS and wireless are still absent. No USB network adapter driver or SSH
  configuration is added in this iteration; establish host enumeration first.

## Resource provenance

ACPI files are in the sibling build repository under
`misc/dell-inspiron-14-3420/acpi`. `usb-test/IORT.dat` is a byte-for-byte copy of
that dump, retained so this flake does not depend on an absolute external path.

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

`iort-irqs.py` validates the saved IORT checksum/mapping and generates the SMMU
IRQ override. This matters: the dump differs from upstream in IRQ order/count,
trigger flags and coherency. `check-dtb.py` checks the final compiled DT, so an
include override cannot silently lose those corrections. Generated sources are
available in `result-usb-dtb/` for inspection. `dtc`/resource checks are not
Linux dt-schema validation or a hardware USB test.

## Getting a real log file after enumeration

The shell entry leaves these in `/run/dell-boot-probe/`:
`dmesg.txt`, `usb.txt`, `clocks.txt`, `regulators.txt`, `cmd-db.txt`.
Nothing is automatically mounted or written to any disk.

With a keyboard working, identify a separate expendable FAT partition using
`cat /proc/partitions`, `blkid`, and `/sys/class/block/*/device`. Do not assume
`/dev/sda1` is the right device. Then mount that **verified** partition manually:

```sh
mkdir -p /mnt/logs
mount -t vfat /dev/VERIFIED_PARTITION /mnt/logs
mkdir -p /mnt/logs/dell-usb-test
cp /run/dell-boot-probe/* /mnt/logs/dell-usb-test/
dmesg > /mnt/logs/dell-usb-test/dmesg-latest.txt
sync
umount /mnt/logs
```

The ISO's EFI partition may be read-only or too small: use a separate log volume.
If no devices enumerate, send the camera capture of the deferred-probe and
USB/PHY/SMMU sections instead. Do not bypass the IOMMU or drop power dependencies
merely to silence a probe error.
