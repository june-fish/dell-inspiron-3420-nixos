{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    dell-kernel = {
      url = ./linux;
      flake = false;
    };
    self.submodules = true;
  };
  outputs =
    {
      self,
      dell-kernel,
      nixpkgs,
      ...
    }:
    let
      # Everything for the Dell is built for aarch64. Two package sets:
      # - pkgs: cross-compiled on this x86_64 desktop. Used for the kernel,
      #   the device trees and the live/iso images. cache.nixos.org has no
      #   cross builds, so everything built from it compiles here.
      # - dell3420 itself uses the native aarch64 set that NixOS makes from
      #   its own nixpkgs.* options, which cache.nixos.org has. What is not
      #   cached builds on an aarch64 machine (the Dell, see
      #   tools/install-ssd.sh deploy).
      pkgs = import nixpkgs {
        localSystem = {
          system = "x86_64-linux";
          config = "x86_64-unknown-linux-gnu";
        };
        crossSystem = {
          system = "aarch64-linux";
          config = "aarch64-unknown-linux-gnu";
        };
        config = {
          allowUnfree = true;
          allowUnsupportedSystem = true;
        };
        overlays = [
          (final: prev: {
            ccacheWrapper = prev.ccacheWrapper.override {
              extraConfig = ''
                export CCACHE_DIR=/var/cache/ccache
                export CCACHE_UMASK=007
                export CCACHE_SLOPPINESS=random_seed
              '';
            };
            # nixpkgs bug: writePython3's flake8 check is a host-platform
            # writeDash script, so cross builds try to exec aarch64 dash on
            # x86 (Exec format error). Hits btrfs-scrub-maybe-cancel from
            # services.btrfs.autoScrub. Skip the lint when cross-compiling.
            writers = prev.writers // {
              writePython3 =
                name: args:
                prev.writers.writePython3 name (
                  args // { doCheck = prev.stdenv.buildPlatform == prev.stdenv.hostPlatform; }
                );
              writePython3Bin = name: final.writers.writePython3 "/bin/${name}";
            };
          })
        ];
      };
      # A path: flake snapshots the whole working tree. Its relative linux
      # input otherwise changes whenever docs/DTBs/menus change, invalidating
      # a multi-hour kernel build. Snapshot *only* the Linux checkout instead.
      kernelSource = builtins.path {
        path = ./linux;
        name = "dell-linux-source";
        filter = path: type: !(pkgs.lib.hasInfix "/.git" (toString path));
      };
      customKernel = pkgs.linuxPackagesFor (
        pkgs.linux_latest.override {
          argsOverride = {
            src = kernelSource;
            version = "7.4.0-rc6";
            modDirVersion = "7.4.0-rc6";
            stdenv = pkgs.ccacheStdenv;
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
      );
    in
    {
      packages.x86_64-linux = {
        default = self.nixosConfigurations.iso.config.system.build.isoImage;
        fast-probe = import ./fast-probe.nix {
          inherit pkgs;
          kernel = self.nixosConfigurations.iso.config.boot.kernelPackages.kernel;
          baselineDtb = self.nixosConfigurations.iso.config.hardware.deviceTree.package;
          usbDtbs = self.nixosConfigurations.iso.config.system.build.dellUsbDtb;
          grubEfi = self.nixosConfigurations.iso.config.system.build.dellProbeEfi;
        };
        live = self.nixosConfigurations.live.config.system.build.dellLiveImage;
        dell-system = self.nixosConfigurations.dell3420.config.system.build.toplevel;
        # Nothing references the cross-built userland once it is packed into an
        # image, so a garbage collection deletes it and the next build
        # recompiles it all. Keep `result-roots` pointing here to prevent that.
        gc-roots = pkgs.buildPackages.linkFarm "dell-gc-roots" [
          {
            name = "live-system";
            path = self.nixosConfigurations.live.config.system.build.toplevel;
          }
          {
            name = "kernel";
            path = self.nixosConfigurations.live.config.boot.kernelPackages.kernel;
          }
          {
            name = "cross-cc";
            path = pkgs.stdenv.cc;
          }
        ];
        usb-test-dtb = self.nixosConfigurations.iso.config.system.build.dellUsbDtb;
        boot-probe-efi = self.nixosConfigurations.iso.config.system.build.dellProbeEfi;
        boot-probe-grub-config = self.nixosConfigurations.iso.config.system.build.dellProbeGrubConfig;
      };
      nixosConfigurations.dell3420 = nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        # No pkgs here: the system uses native aarch64 packages. Only the
        # kernel (customKernel) and the device trees (crossPkgs) are
        # cross-built.
        specialArgs = {
          crossPkgs = pkgs;
          inherit kernelSource customKernel;
        };
        modules = [ ./dell-system.nix ];
      };
      nixosConfigurations.dellstick = nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = {
          crossPkgs = pkgs;
          inherit kernelSource customKernel;
        };
        modules = [ ./dell-stick.nix ];
      };
      nixosConfigurations.live = nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = { inherit pkgs kernelSource; };
        modules = [
          ./live.nix
          { boot.kernelPackages = customKernel; }
        ];
      };
      nixosConfigurations.iso = nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = { inherit pkgs kernelSource; };
        modules = [
          (
            {
              lib,
              modulesPath,
              ...
            }:
            {
              imports = [
                "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
                ./boot-probe.nix
              ];
              boot.kernelPackages = customKernel;
              boot.kernelParams = [
                "copytoram"
                "acpi=off"
              ];
              boot.initrd.verbose = true;
              boot.supportedFilesystems = lib.mkForce [
                "btrfs"
                "cifs"
                "f2fs"
                "jfs"
                "ntfs"
                "reiserfs"
                "vfat"
                "xfs"
              ];
              hardware.deviceTree = {
                enable = true;
                name = "qcom/sc8180xp-dell-inspiron-14-3420.dtb";
              };
            }
          )
        ];
      };
    };
}
