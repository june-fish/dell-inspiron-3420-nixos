# NixOS on the Dell Inspiron 14 3420 (Snapdragon SC8180XP)

**WARNING WARNING WARNING**: this repo (and the `linux/` submodule's commits) was
almost entirely written by AI with very little human oversight. Don't expect
this to work well. If you don't want this machine to only work because of
vibe-coded patches, great! So do I! One day when I have more time I might write
some! But if you're reading this, you can probably get around to it a lot sooner
than I can. So go for it, ignore all this, write real code! But if you just wanna
use Linux and you ended up with this machine somehow, read on at your own peril.
The rest of these words are not my words, they are Claude's words. I do not claim
credit for them.

Hardware support for running NixOS on the Dell Inspiron 14 3420, plus the
bring-up tooling and notes it came out of. What works and what does not:
[STATUS.md](STATUS.md).

## Prebuilt images

CI (`.github/workflows/live-image.yml`) builds the live USB image
(`packages.aarch64-linux.live`, natively on GitHub's arm64 runner) on every
change to the system and kernel. Download it from the
[releases](../../releases) (tagged versions) or from the artifacts of a
[workflow run](../../actions/workflows/live-image.yml). Write it to a USB
stick (everything on the stick is lost):

```sh
sha256sum -c dell-inspiron-14-3420-live-*.img.zst.sha256
zstd -d dell-inspiron-14-3420-live-*.img.zst
sudo dd if=dell-inspiron-14-3420-live-<version>.img of=/dev/sdX bs=4M conv=fsync status=progress
```

Boot it from the firmware's one-time boot menu (Secure Boot off). There is
no keyboard in GRUB: after 3 seconds it boots on its own, alternating on
every power-on between the native-display entry and the known-good one.
Loading the kernel and the large initrd takes a minute or two; the system
then runs from RAM and logs in as `nixos` on the console. The CI image has
no SSH keys (set a password with `passwd` to log in over SSH), no Tailscale
and no Wi-Fi: the Wi-Fi board file cannot be redistributed. Use a USB
Ethernet adapter or a tethering phone. GPU and ADSP firmware are copied from
the Windows partition at boot, so keep Windows installed. On an installed
system the hardware module copies the Wi-Fi board file from Windows too
(`dell-wifi-board`); that service has not been tested on the hardware yet.

## Binary cache

CI pushes the natively built kernel (the one used with the default
`kernel.buildPlatform = null`) to a public Cachix cache, so a laptop can
download it instead of compiling it for hours:

```nix
nix.settings = {
  extra-substituters = [ "https://dell-inspiron-3420-nixos.cachix.org" ];
  extra-trusted-public-keys = [
    "dell-inspiron-3420-nixos.cachix.org-1:+KUXUAhld8Ek8CHvR2RptbMZHHdZjhTlEWRYXCfEQqk="
  ];
};
```

For the first install, pass the same two settings to `nixos-install` or
`nixos-rebuild` with `--option extra-substituters ...` and
`--option extra-trusted-public-keys ...`. Only kernels CI has built are in
it, so a local change to the kernel or its config is still built locally.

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
- `firmware.wifiBoardFile` [null]: the QCA6390 Wi-Fi board file
  (Qualcomm's, not redistributable). null: copied from the Windows partition
  (`bdwlan.elf`) on the first boot, saved in `/var/lib/dell-firmware`, and
  the Wi-Fi driver is reloaded. Or give a path to the file (it then lands in
  the Nix store).

What the module expects from the machine: the EFI system partition mounted
at `/boot`, and the Windows partition labelled `OS` (the factory layout).

## Your own live image, installing over SSH

The live image can be extended from the same flake of your own, for example
with your SSH public keys for `root` and `nixos` (its options: `dellLive`
in `images/live.nix`). Add to the `outputs` above:

```nix
nixosConfigurations.live = dellimg.nixosConfigurations.live.extendModules {
  modules = [ { dellLive.authorizedKeyFiles = [ ./ssh-authorized-keys ]; } ];
};
```

and build `nixosConfigurations.live.config.system.build.dellLiveImage`.

`tools/install-ssd.sh` installs and deploys over SSH. `DELLIMG_FLAKE` names
your flake (this checkout is then used as its `dellimg` input),
`DELLIMG_CONFIG` the configuration in it (default: `example`, this
repository's `hosts/example`), and `DELLIMG_TAILSCALE_SECRET` an optional
sops file with a `tailscale_authkey` for the installed system:

```sh
DELLIMG_FLAKE=path:/your/flake DELLIMG_CONFIG=laptop tools/install-ssd.sh deploy
```

The firmware the hardware needs comes from the machine's own Windows
partition (see the `firmware.*` options above); the ACPI tables can be
dumped with `tools/acpidump`.

## Building from source

Clone with `--recurse-submodules`: the kernel tree is the `linux`
submodule. From the checkout (`path:` so that Nix takes the submodule as it
is on disk):

```sh
nix build "path:$PWD#packages.x86_64-linux.live"    # live image, cross-compiled on x86_64
nix build "path:$PWD#packages.aarch64-linux.live"   # the image CI builds, on an aarch64 host
nix build "path:$PWD#packages.x86_64-linux.usb-test-dtb"   # only the device trees
# the example system: kernel and device trees built on x86_64, the rest on aarch64
nix build "path:$PWD#nixosConfigurations.example.config.system.build.toplevel"
```

The cross-compiled image has the same options as the CI one and builds
its whole userland locally; `packages.x86_64-linux.gc-roots` keeps that
userland from being garbage-collected. `nix fmt` formats the Nix files;
`nix flake check "path:$PWD"` checks the formatting, runs shellcheck over
the scripts, builds the device trees with their tests and evaluates the
NixOS configurations.

## Layout

- `flake.nix`: the outputs: `nixosModules.default`, the `example`, `live`
  and `live-native` configurations, the packages above.
- `modules/dell-inspiron-14-3420/`: the hardware module.
- `nix/`: the kernel config (`kernel.nix`; the source is the `linux`
  submodule, dellimg-linux), the ccache settings and the fixes the
  cross-compiled image needs.
- `usb-test/`: the device trees (built against the kernel's sc8180x.dtsi)
  and the scripts that generate and check them;
  [docs/usb-device-tree.md](docs/usb-device-tree.md) has the notes on the
  first one.
- `ucm/`: the ALSA UCM profile.
- `hosts/example/`: a minimal system using the module
  (`nixosConfigurations.example`).
- `images/`: the live USB image, and an OpenZFS build that no
  configuration uses (see STATUS.md).
- `tools/`: install and deploy scripts run from a desktop over SSH
  (`install-ssd.sh`, `boot-ssd-once.sh`, `dell-reboot.sh`), and the test
  scripts and kernel modules from the bring-up.
- `docs/`: notes on single topics.
- [WINDOWS-BACKUP.md](WINDOWS-BACKUP.md): what was saved from the factory
  SSD, and which partitions the firmware needs.

## License

GPL-2.0-only ([LICENSE](LICENSE)), except files that carry their own SPDX
line:

- The device trees are BSD-3-Clause, like the kernel's sc8180x device trees
  they build on ([LICENSES/BSD-3-Clause](LICENSES/BSD-3-Clause)). Those that
  copy parts of the kernel's `sc8180x.dtsi`, `sc8180x-pmics.dtsi` or the
  Lenovo Flex 5G board file keep those files' copyright lines.
- The ALSA UCM profile in `ucm/` is BSD-3-Clause, based on
  [alsa-ucm-conf](https://github.com/alsa-project/alsa-ucm-conf)'s sdm845
  (Lenovo Yoga C630) profile and its WCD934x/WSA881x sequences.
- `tools/swr-test/qcom.c` and `tools/altmode-debug/pmic_glink_altmode.c`
  are modified copies of Linux drivers, under the drivers' own licence and
  copyright; their headers say what was changed.
- A `.patch` file is under the licence of the project it patches.

The kernel tree in the `linux` submodule has its own terms (its `COPYING`).
