# Small bring-up image (experimental)

`nix build "path:$PWD#fast-probe" -L --out-link result-fast` builds a **raw
FAT USB image**, not an ISO. The output is `result-fast` itself (`.img`); it
contains only the current kernel Image, two USB DTBs, the baseline DTB, GRUB,
and a static BusyBox initramfs. It omits the 1.5 GiB NixOS installer store
squashfs and never tries to mount a root disk. The initramfs prints a short
USB status and holds in RAM. The automatic default is **TRACE initcalls**,
which makes the kernel name the function that kills the panel; the previous isolation stages (no-controller,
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
(the GRUB menu is on camera, `hsphy0` highlighted) and it **blacks out**.
`dellboot14.mp4` ran the missing control, `no-phys`, and that **blacks out
too**, so neither HS PHY is the cause.

What the surviving `no-clocks` variant really suppressed was every interconnect
provider: they all vote through `&apps_bcm_voter` under `rsc@18200000`. Once
the last provider syncs, `icc_sync_state()` zeroes each node's
`init_avg`/`init_peak` and re-applies the aggregate, dropping the firmware's
boot-time NoC bandwidth — and nothing in this DT describes the display, so no
driver re-requests it. `dellboot15.mp4` tested exactly that with `no-icc` and **blacked out anyway**,
refuting it.

Every surviving configuration so far has `rsc@18200000` absent or disabled and
every failing one has it enabled, with PHYs, controller, SMMU and interconnect
each eliminated. `dellboot16.mp4` tested `no-rpmhpd` and **blacked out too**, so that is
refuted as well.

Controller, SMMU, both HS PHYs, all ten interconnect providers and the RPMh
power domains have each now been switched off individually without saving the
display. GCC has never been tested on its own; `rpmh-only` on the image does
that. The `trace` entry (same `no-phys` DT plus `initcall_debug`) found it on the
first run. `dellboot17.mp4` ends at

```
probe of hlos1_vote_mmnoc_mmu_tbu_hf0_gdsc with driver genpd_provider returned 0
```

inside `deferred_probe_initcall`. Those GDSCs are the multimedia-NoC SMMU
translation buffer units — the display's path to memory, left on by firmware
and claimed by nothing in this DT. `gdsc_init()` correctly marks them
`stay_on`, but `of_genpd_sync_state()` clears `stay_on` and powers them off
**without checking `pd_ignore_unused`**, which only ever guarded
`genpd_power_off_unused()`. `no-clocks` survived because it was the one variant
that kept GCC from registering GDSCs at all — it was never about clocks.

`drivers/pmdomain/core.c` is patched to honour `pd_ignore_unused` in both
sync_state paths. See BOOT-RESULTS.md.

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
`dell.poweroff=20`: the initramfs holds 20 seconds, then powers the machine
off. A machine that switches itself off reached userspace even if the screen
went dark on the way. The `baseline` entry keeps its manual hold.

**Check the symlink before writing.** `result-fast` went stale once while newer
images sat in the store, so a test ran an older menu than intended. Confirm the
menu you expect is really on the image before writing it:

```sh
mtype -i "$(readlink -f result-fast)" ::/EFI/BOOT/grub.cfg | grep -E 'set default|--id'
```
