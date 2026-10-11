# Small bring-up image (experimental)

`nix build "path:$PWD#fast-probe" -L --out-link result-fast` builds a **raw
FAT USB image**, not an ISO. The output is `result-fast` itself (`.img`); it
contains only the current kernel Image, two USB DTBs, the baseline DTB, GRUB,
and a static BusyBox initramfs. It omits the 1.5 GiB NixOS installer store
squashfs and never tries to mount a root disk. The initramfs prints a short
USB status and holds in RAM. The automatic default is **isolation (controller
+ SMMU + PHYs disabled)**, the control for dellboot13; the previous isolation stages (no-controller,
no-SMMU, no-clocks and no-PHY), the USB2 host entry and the known-working
minimal DT entry all remain selectable in GRUB.

**Kernel cache caveat:** `flake.nix` now snapshots only `linux/` for the kernel
source, excluding `linux/.git`. DT/menu/initramfs/docs edits no longer change
the kernel derivation; this was verified by comparing its `.drv` path across a
DT edit. This change gives the kernel a **new Nix store identity**, so it may
need one more kernel build before subsequent iterations become fast. Actual
changes to `linux/` source or kernel config still trigger a kernel rebuild.

This is a *whole-device* FAT image with no partition table. UEFI superfloppy
boot support varies; if the Dell firmware does not offer it in the boot menu,
use the original ISO instead. **Do not overwrite the internal SSD.** Check the
removable block device path and size before writing, e.g. `lsblk -o NAME,SIZE,MODEL,TRAN`.
Then write with your normal image writer and safely eject. Do not write the
`result/iso/*.iso` file when testing this target. The probe is RAM-only; no
logs survive power-off.

`dellboot7.mp4` still blacks out during early initialization with the DWC3
wrapper disabled. Consequently xHCI probe is not necessary for display loss.
`dellboot8.mp4` confirms the 89 MiB fast image boots GRUB and enters Linux,
but it also blacks out before reaching initramfs with the controller disabled.
This does not establish whether the remaining cause is SMMU, clocks, power,
interconnect, or another shared dependency. The next default entry also disables
the apps SMMU; with the USB wrapper disabled, no USB DMA-capable device can probe.
`dellboot9.mp4` shows the controller+SMMU-disabled test still blacking out.
The next default entry additionally disables GCC and RPMh RSC provider nodes.
`dellboot10.jpg` confirms the no-clocks entry reaches `/init` and holds in RAM.
For the next A/B test, the automatic entry enables GCC/RPMh again but disables
both SNPS USB2 PHY nodes; the controller and SMMU remain disabled. This is not
a usable USB configuration. `dellboot11.mp4` confirms this no-PHY entry also
reaches the initramfs hold with GCC/RPMh enabled. The next test enables only
MP0 HS PHY (MP1 stays disabled) while the USB controller and SMMU remain off.
Compare with the previous no-PHY entry and keep the baseline available.
`dellboot12.mp4` freezes silently between `free_initmem()` and
`run_init_process()` with the panel still lit, but **which DT variant it booted
is unknown**: the recording starts after GRUB and the isolation entries shared
one command line. `dellboot13.mp4` is the first run with a confirmed variant
(the GRUB menu is on camera, `hsphy0` highlighted) and it **blacks out** at
about kernel time 5.8 s. Because the DWC3 controller is disabled in that DT,
the PHY driver's `qcom_snps_hsphy_init()` never runs, so the PHY node is an
unlikely cause; the untested control is `no-phys`, now the GRUB default. See
BOOT-RESULTS.md.

**Every entry now identifies itself.** GRUB echoes the variant id and DTB name
and pauses three seconds before handing off; the kernel receives
`dell.probe=<id>`; and the initramfs banner prints that id, the DT `model`, and
the live `status` of the USB, SMMU, GCC, RPMh and both HS PHY nodes. Probe
entries also pass `watchdog_thresh=5 rcupdate.rcu_cpu_stall_timeout=10
hung_task_timeout_secs=20`, which needs no kernel rebuild because the relevant
detectors are already compiled in. The `baseline` entry keeps its original
minimal command line on purpose, as the known-good anchor.

**Blackouts leave no console.** Once the panel dies there is nothing left to
print to and this board has no serial, so probe entries pass
`dell.poweroff=45`: the initramfs holds 45 seconds, then powers the machine
off. A machine that switches itself off reached userspace even if the screen
went dark on the way. The `baseline` entry keeps its manual hold.

**Check the symlink before writing.** `result-fast` went stale once while newer
images sat in the store, so a test ran an older menu than intended. Confirm the
menu you expect is really on the image before writing it:

```sh
mtype -i "$(readlink -f result-fast)" ::/EFI/BOOT/grub.cfg | grep -E 'set default|--id'
```
