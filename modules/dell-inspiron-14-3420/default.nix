# Hardware support for the Dell Inspiron 14 3420 (Qualcomm SC8180XP).
#
# Import this module (the flake's nixosModules.default) into a NixOS
# configuration for this laptop. Importing it is enough: the kernel, device
# tree, boot loader, firmware, power management and GPU/audio fixes are all
# switched on. Everything the user picks (file systems, desktop, users) stays
# in the configuration that imports it. The options below select how the
# hardware parts are built and installed.
#
# kernelSource: the dellimg Linux tree, supplied by the flake.
{ kernelSource }:
{ config, lib, pkgs, ... }:
let
  cfg = config.hardware.dell-inspiron-14-3420;
in
{
  imports = [
    ./kernel.nix
    ./boot.nix
    ./firmware.nix
    ./power.nix
    ./graphics.nix
    ./audio.nix
    ./bluetooth.nix
  ];

  options.hardware.dell-inspiron-14-3420 = {
    kernel = {
      buildPlatform = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "x86_64-linux";
        description = ''
          Build the kernel and the device trees on this platform instead of
          natively on aarch64. A full kernel build on the laptop takes hours;
          cross-compiling on an x86_64 machine is much faster. The rest of the
          system stays native (and comes from the binary cache).
        '';
      };
      ccache = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Build the kernel through ccache (/var/cache/ccache). The machine
          that builds it must have that directory in its Nix sandbox, e.g.
          programs.ccache.enable plus
          nix.settings.extra-sandbox-paths = [ "/var/cache/ccache" ].
        '';
      };
    };

    deviceTree = lib.mkOption {
      type = lib.types.str;
      default = "sc8180xp-dell-ssd.dtb";
      description = ''
        Device tree the boot loader loads, from the dellimg device trees
        (usb-test/). The default describes everything that works on an
        install to the internal NVMe: display, GPU, ADSP (battery and
        charging), Type-C with USB3 and DisplayPort, audio, Wi-Fi and
        Bluetooth, keyboard, touchpad.
      '';
    };

    bootloader.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Install the dellimg GRUB to EFI/dell-linux on the FAT partition at
        /boot, with the current and previous generation and an automatic
        fallback to the previous one if a boot never completes. The device
        tree has to be loaded by the boot loader on this machine.
      '';
    };

    firmware.fromWindows = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        At every boot, copy the GPU zap shader and the ADSP/CDSP images from
        the Windows partition (labelled OS, mounted read-only) and load the
        GPU driver. These files exist only in Windows' driver store. A copy
        is kept in /var/lib/dell-firmware for boots where Windows cannot be
        mounted. Without them there is no GPU and no battery information.
      '';
    };

    # Set by kernel.nix: the package set the kernel and device trees are
    # built with, and the device trees.
    kernelPkgs = lib.mkOption {
      type = lib.types.raw;
      internal = true;
      readOnly = true;
    };
    deviceTrees = lib.mkOption {
      type = lib.types.package;
      internal = true;
      readOnly = true;
    };
  };

  config._module.args.dellKernelSource = kernelSource;
}
