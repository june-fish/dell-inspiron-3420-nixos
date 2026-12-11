# dellimg: NixOS on the Dell Inspiron 14 3420 (Snapdragon SC8180XP)

Hardware support for running NixOS on the Dell Inspiron 14 3420, plus the
bring-up tooling and notes it came out of. What works and what does not:
[STATUS.md](STATUS.md).

## Using it in your own configuration

The flake exports one NixOS module, `nixosModules.default`. Importing it is
enough to get the kernel, device tree, boot loader, firmware, power
management and the GPU/audio fixes; your configuration supplies the rest
(file systems, desktop, users).

```nix
{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    # git+https with submodules=1: the kernel tree is a submodule, which
    # github: tarballs do not include.
    dellimg = {
      url = "git+https://github.com/june-fish/dell-inspiron-3420-nixos?submodules=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, dellimg, ... }: {
    nixosConfigurations.laptop = nixpkgs.lib.nixosSystem {
      modules = [
        dellimg.nixosModules.default
        ./configuration.nix
      ];
    };
  };
}
```

Options (all under `hardware.dell-inspiron-14-3420`, defaults in brackets):

- `kernel.buildPlatform` [null]: build the kernel and device trees on
  another platform, e.g. `"x86_64-linux"` to cross-compile them on a
  desktop. The rest of the system stays native aarch64 and comes from
  cache.nixos.org. A native kernel build on the laptop takes hours.
- `kernel.ccache` [false]: build the kernel through ccache. The build
  machine needs `/var/cache/ccache` in its Nix sandbox
  (`programs.ccache.enable` and `nix.settings.extra-sandbox-paths`).
- `deviceTree` ["sc8180xp-dell-ssd.dtb"]: the device tree to boot with.
- `bootloader.enable` [true]: install the dellimg GRUB to
  `/boot/EFI/dell-linux` (the device tree has to be loaded by the boot
  loader on this machine), keeping the current and previous generation with
  an automatic fallback to the previous one if a boot never completes. Add a
  firmware boot entry for `\EFI\dell-linux\grubaa64.efi` once (efibootmgr).
- `firmware.fromWindows` [true]: copy the GPU zap shader and the ADSP/CDSP
  images (which exist only in Windows' driver store) from the Windows
  partition at every boot. Keep Windows installed (it can be shrunk):
  without these files there is no GPU acceleration and no battery
  information.
- `firmware.wifiBoardFile` [null]: the QCA6390 Wi-Fi board file. Qualcomm's
  and not redistributable, so it is not in this repository. null: copied from
  the Windows partition (`bdwlan.elf`) on the first boot, saved in
  `/var/lib/dell-firmware`, and the Wi-Fi driver is reloaded. Or give a path
  to the file (it then lands in the Nix store: keep that configuration
  private).

What the module expects from the machine: the EFI system partition mounted
at `/boot`, and the Windows partition labelled `OS` (the factory layout).

## Private files

Nothing private or proprietary is in this repository: no keys, no secrets,
and none of Qualcomm's or Dell's files (the firmware is copied from your own
Windows partition, the ACPI tables can be dumped with `tools/acpidump`). Keep
your own system in a flake of your own that takes this one as an input:

```nix
{
  inputs.dellimg.url = "git+https://github.com/june-fish/dell-inspiron-3420-nixos?submodules=1";
  outputs = { dellimg, ... }: let inherit (dellimg.inputs.nixpkgs) lib; in {
    nixosConfigurations.laptop = lib.nixosSystem {
      modules = [ dellimg.nixosModules.default ./configuration.nix ];
    };
    # The live image with your SSH keys (options: images/live.nix, dellLive).
    nixosConfigurations.live = dellimg.nixosConfigurations.live.extendModules {
      modules = [ { dellLive.authorizedKeyFiles = [ ./ssh-authorized-keys ]; } ];
    };
  };
}
```

`tools/install-ssd.sh` installs and deploys from such a flake over SSH:
`DELLIMG_FLAKE=path:/your/flake DELLIMG_CONFIG=laptop tools/install-ssd.sh deploy`
(this checkout is then used as the `dellimg` input).

## Layout

- `modules/dell-inspiron-14-3420/`: the hardware module.
- `nix/kernel.nix`: the kernel config; the source is the `linux` submodule
  (dellimg-linux).
- `usb-test/`: the device trees (built against the kernel's sc8180x.dtsi).
- `hosts/example/`: a minimal system using the module
  (`nixosConfigurations.example`).
- `images/`: the live USB image and boot probes used during bring-up.
- `tools/`: install, deploy and test scripts run from a desktop over SSH.

## License

GPL-2.0-only ([LICENSE](LICENSE)), except files that carry their own SPDX
line: the device trees are BSD-3-Clause, like the kernel's `sc8180x.dtsi`
they build on. The kernel tree in the `linux` submodule has its own terms.
