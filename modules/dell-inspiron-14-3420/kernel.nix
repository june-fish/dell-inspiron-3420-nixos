# The dellimg kernel, its command line and the initrd modules.
{
  config,
  lib,
  pkgs,
  dellKernelSource,
  ...
}:
let
  cfg = config.hardware.dell-inspiron-14-3420;
  overlays = lib.optional cfg.kernel.ccache (import ../../nix/ccache-overlay.nix);
  # Native, or cross from cfg.kernel.buildPlatform to this system.
  kernelPkgs =
    if cfg.kernel.buildPlatform == null then
      pkgs.appendOverlays overlays
    else
      import pkgs.path {
        localSystem = cfg.kernel.buildPlatform;
        crossSystem = pkgs.stdenv.hostPlatform.system;
        inherit overlays;
      };
  kernel = import ../../nix/kernel.nix {
    pkgs = kernelPkgs;
    src = dellKernelSource;
    inherit (cfg.kernel) ccache;
  };
in
{
  hardware.dell-inspiron-14-3420.kernelPkgs = kernelPkgs;

  nixpkgs.hostPlatform = lib.mkDefault "aarch64-linux";

  boot.kernelPackages = kernelPkgs.linuxPackagesFor kernel;
  boot.kernelParams = [
    "console=tty0"
    "clk_ignore_unused"
    "pd_ignore_unused"
    # Core idle states are in the ssd tree (cluster states cannot be used:
    # see usb-test/default.nix); teo picks the deeper state more often than
    # menu did (menu left cpu0 in WFI ~10k times in 400 s when the core
    # state would have fit).
    "cpuidle.governor=teo"
    "acpi=off"
    # ASPM stays off at boot (L1 once dropped the NVMe link 40 ms after its
    # queues came up), but not compiled out of reach: per-link sysfs
    # switches (link/l1_aspm) let single links be tried at runtime.
    # dell-aspm (power.nix) enables it once the system is up.
    "pcie_aspm.policy=performance"
    # USB devices may autosuspend after 2 s; with dell-usb-runtime-pm the
    # controllers and PHYs of idle ports then power down too (-0.27 W measured
    # with one empty port; a suspended port wakes on hotplug).
    "usbcore.autosuspend=2"
    "msm.separate_gpu_kms=1"
    # 64 KiB-aligned GPU addresses: on the Adreno 680 a GMEM tile load reads
    # from the 64 KiB block the render target starts in; with page-aligned
    # buffers that is partly below the buffer and raised CCU translation
    # faults and GPU recoveries (2026-12-11). dellimg kernel
    # parameter; covers GL (kernel-allocated addresses), not Vulkan.
    "msm.gem_iova_align=65536"
    # Loaded by dell-gpu-firmware (firmware.nix) once the Windows-only
    # firmware is in place. venus_core: the video codec, only present with
    # the ssd-venus device tree; its probe fails for good without firmware.
    "modprobe.blacklist=msm,qcom_q6v5_pas,venus_core"
    # Native display: msm scans out from CMA without the SMMU. 256M ran out
    # on a 4K monitor (USB-C to HDMI, 2026-12-10): each 3840x2160 scanout
    # buffer is 34 MB contiguous, allocations failed with 135 MB free
    # (fragmented), and mutter froze both outputs. CMA pages serve movable
    # allocations while unused, so a larger pool costs little.
    #
    # The pool has to sit below 4 GiB (DPU plane addresses are 32 bit) and
    # the only block there that can hold it is 0xa0000000-0xe55e0000
    # (1109 MiB; its top is wherever the firmware put the initrd). 1 GiB
    # leaves about 85 MiB of slack. The EFI stub of the dellimg kernel keeps
    # the KASLR'd image above 4 GiB (387eaa95d692); before that the image
    # landed in this block on some boots and the reservation failed (no
    # picture, 2026-12-11).
    "cma=1G"
    "msm.kms_no_iommu=1"
    # eDP PSR: the LG LP140WFB panel advertises PSR1 (DPCD 0x70 = 0x01) and
    # "msm.psr_enabled=1" does enter self-refresh (display pipeline about
    # 0.7 W measured), but the panel then shows black with the backlight on,
    # also right after a fresh GDM start (2026-10-16, camera-verified; DRM
    # warns "driver disabled vblank in self-refresh"). Off until the DPU/panel
    # PSR sequence is understood.
    # KFENCE toggles its allocation gate on a timer (9 wakeups/s at idle);
    # a debugging aid this machine does not need.
    "kfence.sample_interval=0"
    # Leave the display GDSC on through system sleep. Turning it off in the
    # noirq phase while a DisplayPort alt-mode link is up (dock monitor) hung
    # every s2idle until the watchdog reset the machine; bisected with the
    # PM-core skip_noirq knob, 2026-10-23. With it, docked
    # suspend keeps the monitor and resumes with it.
    "core.sleep_keep_on=mdss_gdsc"
  ];

  # (pcie_qcom is built into the kernel; the PHY and nvme are modules.)
  boot.initrd.includeDefaultModules = false;
  boot.initrd.availableKernelModules = [
    "nvme"
    "phy_qcom_qmp_pcie"
    "btrfs"
    "ext4"
    "vfat"
    "nls_cp437"
    "nls_iso8859_1"
    "i2c_qcom_geni"
    "i2c_hid_of"
    "hid_multitouch"
    "usb_storage"
    "uas"
    "sd_mod"
  ];
  boot.initrd.kernelModules = [
    "phy_qcom_qmp_pcie"
    "nvme"
  ];
}
