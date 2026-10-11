# Small bring-up image (experimental)

`nix build "path:$PWD#fast-probe" -L --out-link result-fast` builds a **raw
FAT USB image**, not an ISO. The output is `result-fast` itself (`.img`); it
contains only the current kernel Image, two USB DTBs, the baseline DTB, GRUB,
and a static BusyBox initramfs. It omits the 1.5 GiB NixOS installer store
squashfs and never tries to mount a root disk. The initramfs prints a short
USB status and holds in RAM. The default GRUB entry is **isolation (controller
disabled)**, followed by USB2 host and known-working minimal DT entries.

**First build caveat:** the kernel is still taken from the local Linux source;
if that source commit or kernel configuration changed, Nix must build the full
kernel once (including modules). Subsequent DT/menu/initramfs-only edits reuse
that cached kernel. This does not speed up kernel source/config changes.

This is a *whole-device* FAT image with no partition table. UEFI superfloppy
boot support varies; if the Dell firmware does not offer it in the boot menu,
use the original ISO instead. **Do not overwrite the internal SSD.** Check the
removable block device path and size before writing, e.g. `lsblk -o NAME,SIZE,MODEL,TRAN`.
Then write with your normal image writer and safely eject. Do not write the
`result/iso/*.iso` file when testing this target. The probe is RAM-only; no
logs survive power-off.

`dellboot7.mp4` still blacks out during early initialization with the DWC3
wrapper disabled. Consequently xHCI probe is not necessary for display loss.
This does not establish whether the remaining cause is SMMU, clocks, power,
interconnect, or another shared dependency. Use the fast isolation entry for
further A/B tests and keep the known-working baseline available.
