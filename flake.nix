{
  description = "NixOS on the Dell Inspiron 14 3420 (Qualcomm SC8180XP)";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    # linux/ is the dellimg-linux kernel tree.
    self.submodules = true;
  };

  outputs =
    { self, nixpkgs, ... }:
    let
      inherit (nixpkgs) lib;

      # Only the Linux checkout, so that changes to docs, device trees or
      # tools elsewhere in the repo do not invalidate a multi-hour kernel
      # build.
      kernelSource = builtins.path {
        path = ./linux;
        name = "dell-linux-source";
        filter = path: type: !(lib.hasInfix "/.git" (toString path));
      };

      # Everything cross-compiled from x86_64 on the desktop: the live and
      # probe images, and their kernel. (The installed system is native,
      # with only its kernel and device trees cross-built; see
      # hardware.dell-inspiron-14-3420.kernel.buildPlatform.)
      crossPkgs = import nixpkgs {
        localSystem = "x86_64-linux";
        crossSystem = "aarch64-linux";
        config = {
          allowUnfree = true;
          allowUnsupportedSystem = true;
        };
        overlays = [
          (import ./nix/ccache-overlay.nix)
          (import ./nix/cross-fixes.nix)
        ];
      };
      crossKernel = crossPkgs.linuxPackagesFor (
        import ./nix/kernel.nix {
          pkgs = crossPkgs;
          src = kernelSource;
          ccache = true;
        }
      );

      # The live/iso images take the cross package set as their pkgs.
      imageSystem =
        modules:
        lib.nixosSystem {
          system = "aarch64-linux";
          specialArgs = {
            pkgs = crossPkgs;
            inherit kernelSource;
          };
          modules = modules ++ [ { boot.kernelPackages = crossKernel; } ];
        };

      iso = self.nixosConfigurations.iso.config;
    in
    {
      # Hardware support, for importing into any NixOS configuration for this
      # laptop. See modules/dell-inspiron-14-3420/default.nix for the options.
      nixosModules = {
        dell-inspiron-14-3420 = import ./modules/dell-inspiron-14-3420 { inherit kernelSource; };
        default = self.nixosModules.dell-inspiron-14-3420;
      };

      nixosConfigurations = {
        # A minimal system using the hardware module.
        example = lib.nixosSystem {
          modules = [
            self.nixosModules.default
            ./hosts/example
          ];
        };
      }
      # The author's own systems; not part of the public export
      # (tools/export-public.sh).
      // lib.optionalAttrs (builtins.pathExists ./hosts/dell3420) {
        # The installed system on the SSD.
        dell3420 = lib.nixosSystem {
          modules = [
            self.nixosModules.default
            ./hosts/dell3420
          ];
        };
        # The same system with its root on the boot stick.
        dellstick = lib.nixosSystem {
          modules = [
            self.nixosModules.default
            ./images/dell-stick.nix
          ];
        };
      }
      // {
        # RAM-booted live image on the boot stick.
        live = imageSystem [ ./images/live.nix ];
        # Boot probe ISO (acpi=off, the first bring-up device tree).
        iso = imageSystem [
          (
            { lib, modulesPath, ... }:
            {
              imports = [
                "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
                ./images/boot-probe.nix
              ];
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

      packages.x86_64-linux = {
        default = iso.system.build.isoImage;
        dell-system = self.nixosConfigurations.dell3420.config.system.build.toplevel;
        live = self.nixosConfigurations.live.config.system.build.dellLiveImage;
        usb-test-dtb = iso.system.build.dellUsbDtb;
        boot-probe-efi = iso.system.build.dellProbeEfi;
        boot-probe-grub-config = iso.system.build.dellProbeGrubConfig;
        fast-probe = import ./images/fast-probe.nix {
          pkgs = crossPkgs;
          kernel = iso.boot.kernelPackages.kernel;
          baselineDtb = iso.hardware.deviceTree.package;
          usbDtbs = iso.system.build.dellUsbDtb;
          grubEfi = iso.system.build.dellProbeEfi;
        };
        # Nothing references the cross-built userland once it is packed into
        # an image, so a garbage collection deletes it and the next build
        # recompiles it all. Keep `result-roots` pointing here to prevent
        # that.
        gc-roots = crossPkgs.buildPackages.linkFarm "dell-gc-roots" [
          {
            name = "live-system";
            path = self.nixosConfigurations.live.config.system.build.toplevel;
          }
          {
            name = "kernel";
            path = crossKernel.kernel;
          }
          {
            name = "cross-cc";
            path = crossPkgs.stdenv.cc;
          }
        ];
      };
    };
}
