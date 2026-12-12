# The dellimg kernel: Linux from the `linux` submodule (dellimg-linux) with
# the config this machine needs. Takes the package set to build with: the
# native aarch64 one, or a cross set (x86_64 -> aarch64) for faster builds.
# Returns the kernel; wrap it in linuxPackagesFor for boot.kernelPackages.
#
# ccache = true builds through pkgs.ccacheStdenv. Only for a host that sets
# up the cache (programs.ccache plus nix.settings.extra-sandbox-paths).
{
  pkgs,
  src,
  ccache ? false,
}:
let
  inherit (pkgs) lib;
in
pkgs.linux_latest.override {
  argsOverride = lib.optionalAttrs ccache { stdenv = pkgs.ccacheStdenv; } // {
    inherit src;
    version = "7.4.0-rc6";
    modDirVersion = "7.4.0-rc6";
    structuredExtraConfig =
      with pkgs.lib;
      with kernel;
      {
        MODULE_COMPRESS = mkForce yes;
        MODULE_COMPRESS_ZSTD = mkForce yes;
        MODULE_COMPRESS_XZ = mkForce no;

        # Early boot must not depend on a module or a GPU/clock driver.
        EFI = yes;
        EFI_STUB = yes;
        EFI_ARMSTUB_DTB_LOADER = yes;
        EFI_EARLYCON = yes;
        ARM_GIC_V3 = yes;
        ARM_ARCH_TIMER = yes;
        ARM_PSCI_FW = yes;
        BLK_DEV_INITRD = yes;
        DEVTMPFS = yes;
        PRINTK = yes;
        TTY = yes;
        VT = yes;
        VT_CONSOLE = yes;
        FRAMEBUFFER_CONSOLE = yes;
        IKCONFIG = yes;
        IKCONFIG_PROC = yes;

        # USB-A test DT: drivers must be present before initrd udev.
        QCOM_SCM = yes;
        QCOM_COMMAND_DB = yes;
        QCOM_RPMH = yes;
        QCOM_RPMHPD = yes;
        QCOM_CLK_RPMH = yes;
        SC_GCC_8180X = yes;
        REGULATOR_QCOM_RPMH = yes;
        INTERCONNECT_QCOM_SC8180X = yes;
        QCOM_PDC = yes;
        ARM_SMMU = yes;
        PHY_QCOM_USB_SNPS_FEMTO_V2 = yes;
        PHY_QCOM_QMP = yes;
        PHY_QCOM_QMP_USB = yes;
        USB = yes;
        USB_DWC3 = yes;
        USB_DWC3_QCOM = yes;
        USB_XHCI_HCD = yes;
        USB_XHCI_PLATFORM = yes;
        USB_STORAGE = yes;
        USB_UAS = yes;
        SCSI = yes;
        BLK_DEV_SD = yes;
        HID = yes;
        HID_GENERIC = yes;
        USB_HID = yes;
        INPUT_EVDEV = yes;
        DEBUG_FS = yes;

        # Preserve the firmware GOP display. Avoid competing fb drivers.
        DRM = yes;
        DRM_MSM = module;
        # A desktop needs a KMS device, and there is no native display
        # driver yet. simpledrm provides one on top of the firmware
        # framebuffer (replacing efifb, which is fbdev only).
        DRM_SIMPLEDRM = yes;
        # DMABUF_DEBUG (default y with DEBUG_KERNEL) hands importers an
        # sg_table with the pages stripped out. msm's importer maps
        # imported buffers from those pages, so with it on every
        # buffer shared from simpledrm ends up unmapped in the GPU's
        # address space: translation faults and a black screen as soon
        # as the Adreno renders to the display.
        DMABUF_DEBUG = mkForce no;
        # Built in so that it can guard the boot itself (see
        # qcom_wdt.early_enable in the local kernel tree).
        QCOM_WDT = mkForce yes;
        # pstore: ramoops RAM does not survive a reset on this machine (the
        # firmware clears it); records go to EFI variables (efi-pstore).
        PSTORE_RAM = mkForce yes;
        PSTORE_CONSOLE = yes;
        PSTORE_PMSG = yes;
        # A device PM callback that stalls panics (with its backtrace) before
        # the hardware watchdog resets; efi-pstore keeps the record.
        DPM_WATCHDOG = yes;
        # Timer-events-oriented cpuidle governor: menu left the cores in
        # WFI thousands of times when the core state would have fit.
        CPU_IDLE_GOV_TEO = yes;
        DPM_WATCHDOG_TIMEOUT = freeform "8";
        DPM_WATCHDOG_WARNING_TIMEOUT = freeform "4";
        # The display clock controller parks the MDP clock on XO when it
        # probes, which ends the firmware picture. As a module (and
        # blacklisted in the display test entry) it only touches
        # hardware when loaded by hand: modprobe dispcc_sm8250.
        SM_DISPCC_8250 = mkForce module;
        # The GPU SMMU (built in) waits for the GPU clock controller's
        # GDSC. As a module loaded from the root fs it arrives after
        # the 10 s deferred-probe timeout: arm-smmu 2ca0000 fails with
        # -110 and the Adreno never probes (first 7.4 boots,
        # 2026-12-11; nixpkgs' default flipped from y to m).
        SM_GPUCC_8150 = yes;
        # Embedded controller (local kernel tree): OS-present flag, sleep
        # notifications, events.
        EC_DELL_INSPIRON_3420 = module;
        SYSFB_SIMPLEFB = yes;
        FB = yes;
        FB_EFI = yes;

        # GPU/display drivers for unrelated platforms.
        DRM_RADEON = mkForce no;
        DRM_XE = mkForce no;
        DRM_ETNAVIV = mkForce no;
        DRM_EXYNOS = mkForce no;
        DRM_LIMA = mkForce no;
        DRM_PANFROST = mkForce no;
        DRM_PANTHOR = mkForce no;
        DRM_POWERVR = mkForce no;
        DRM_V3D = mkForce no;
        DRM_TEGRA = mkForce no;
        DRM_MEDIATEK = mkForce no;
        DRM_MESON = mkForce no;
        DRM_RCAR_DU = mkForce no;
        DRM_RZG2L_DU = mkForce no;
        DRM_STM = mkForce no;
        DRM_TIDSS = mkForce no;
        DRM_ZYNQMP_DPSUB = mkForce no;
        DRM_HISI_HIBMC = mkForce no;
        DRM_HISI_KIRIN = mkForce no;
        DRM_PL111 = mkForce no;
        DRM_KOMEDA = mkForce no;
        DRM_MALI_DISPLAY = mkForce no;
        DRM_IMX_DCSS = mkForce no;
        DRM_IMX_LCDIF = mkForce no;
        DRM_MXSFB = mkForce no;
      };
    preConfigure = ''
      export NIX_CFLAGS_COMPILE="$(echo "$NIX_CFLAGS_COMPILE" | sed -e "s/-frandom-seed=[^-]*//")"
    '';
  };
}
