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
[releases](../../releases) (tagged versions; how they are numbered and
made: [docs/RELEASING.md](docs/RELEASING.md)) or from the artifacts of a
[workflow run](../../actions/workflows/live-image.yml). Write it to a USB
stick (everything on the stick is lost):

```sh
sha256sum -c --ignore-missing SHA256SUMS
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

CI pushes the kernel it builds natively on aarch64 (the one a system with
the default `kernel.buildPlatform = null` uses) to a public Cachix cache,
so a laptop can download it instead of compiling it for hours:

```nix
nix.settings = {
  extra-substituters = [ "https://dell-inspiron-3420-nixos.cachix.org" ];
  extra-trusted-public-keys = [
    "dell-inspiron-3420-nixos.cachix.org-1:+KUXUAhld8Ek8CHvR2RptbMZHHdZjhTlEWRYXCfEQqk="
  ];
};
```

A cache hit needs the same kernel derivation CI built: this repository's
kernel tree and config (a release tag, or a commit on `main` whose `Live
image` run has finished) **and the same nixpkgs**. Let your flake's
`nixpkgs` input follow this flake's (`nixpkgs.follows = "dellimg/nixpkgs"`,
as below); with a nixpkgs of your own the kernel is built locally. The
cross-compiled kernel (`kernel.buildPlatform = "x86_64-linux"`) is a
different derivation and is not in the cache either.

## Using it in your own configuration

The flake exports one NixOS module, `nixosModules.default`. Importing it is
enough to get the kernel, device tree, boot loader, firmware, power
management and the GPU/audio fixes; your configuration supplies the rest
(file systems, desktop, users). Pin a release tag (see
[docs/RELEASING.md](docs/RELEASING.md) for the version scheme):

```nix
{
  inputs = {
    # git+https with submodules=1: the kernel tree is a submodule, which
    # github: tarballs do not include. ?ref=main&submodules=1 follows
    # development instead of a release.
    dellimg.url = "git+https://github.com/june-fish/dell-inspiron-3420-nixos?ref=refs/tags/v2026.12.0&submodules=1";
    # The nixpkgs the release was built and cached with.
    nixpkgs.follows = "dellimg/nixpkgs";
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

`nix flake init -t "git+https://github.com/june-fish/dell-inspiron-3420-nixos?ref=refs/tags/v2026.12.0&submodules=1"`
writes this `flake.nix` with a starting `configuration.nix`
([templates/default](templates/default)), which also keeps the binary cache
configured for later rebuilds. Moving to a newer release is changing the tag
in `flake.nix` and `nix flake update dellimg`. Fetching the flake clones the
kernel repository (about 3 GB in `~/.cache/nix`, once).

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

## Installing on the SSD

From the live image, with the laptop itself doing the install. Everything
except the kernel and the device trees comes from cache.nixos.org, the
kernel from the binary cache above. The live system runs from RAM, so the
steps below send Nix's git cache (about 3 GB: the kernel repository is a
submodule, and `shallow=1` does not make that smaller) and its temporary
files to the SSD; the flake's source (about 1.7 GB) is still copied into
RAM once. These steps have not yet been run end to end on the hardware.

1. Shrink Windows from inside Windows (keep it: the GPU and ADSP firmware
   are copied from it, see `firmware.fromWindows`) and boot the live image.
   Connect a USB Ethernet adapter or a tethering phone (the CI image has no
   Wi-Fi) and become root (`sudo -i`).
2. In the free space, make a FAT32 partition of type "EFI System" (1 GiB)
   for the boot loader and one for the system, and label them as the
   template's `configuration.nix` expects:

   ```sh
   lsblk -o NAME,SIZE,LABEL,PARTLABEL /dev/nvme0n1   # find the new partitions
   mkfs.vfat -F 32 -n DELLBOOT /dev/nvme0n1pX
   mkfs.ext4 -L nixos /dev/nvme0n1pY
   mount /dev/disk/by-label/nixos /mnt
   mkdir -p /mnt/boot && mount -o umask=0077 /dev/disk/by-label/DELLBOOT /mnt/boot
   mkdir -p /mnt/var/tmp && export TMPDIR=/mnt/var/tmp XDG_CACHE_HOME=/mnt/var/tmp/cache
   ```

   Leave the Windows partitions, including its EFI partition and the one
   labelled `OS`, alone.
3. Fetch the template ([templates/default](templates/default)) for the
   release you install and edit it: users, file systems if you chose
   others, desktop:

   ```sh
   mkdir -p /mnt/etc/nixos && cd /mnt/etc/nixos
   v=v2026.12.0
   for f in flake.nix configuration.nix; do
     curl -fLO "https://raw.githubusercontent.com/june-fish/dell-inspiron-3420-nixos/$v/templates/default/$f"
   done
   sed -i "s|refs/tags/v2026.12.0|refs/tags/$v|" flake.nix
   nano configuration.nix
   ```

   (`nix flake init -t` gives the same two files, but fetches the whole
   repository first.) Keeping them in a git repository of your own makes it
   easy to move them to your desktop later; a flake in a git repository
   sees only the files that are `git add`ed.
4. Install, with the binary cache passed on the command line (the live
   system does not know it yet):

   ```sh
   nixos-install --flake /mnt/etc/nixos#laptop \
     --option extra-substituters https://dell-inspiron-3420-nixos.cachix.org \
     --option extra-trusted-public-keys dell-inspiron-3420-nixos.cachix.org-1:+KUXUAhld8Ek8CHvR2RptbMZHHdZjhTlEWRYXCfEQqk=
   nixos-enter --root /mnt -c 'passwd me'
   rm -rf /mnt/var/tmp/cache
   ```

   If it starts compiling `linux-7.4...`, the kernel is not in the cache
   (nixpkgs not following `dellimg/nixpkgs`, or CI has not finished that
   commit): stop it and check, a native build takes hours.
5. Add a firmware boot entry for the boot loader the module installed, and
   reboot without the stick:

   ```sh
   efibootmgr -c -d /dev/nvme0n1 -p X -L "NixOS" -l '\EFI\dell-linux\grubaa64.efi'
   ```

   (`-p X`: the partition number of DELLBOOT.) The first boot copies the
   Wi-Fi board file and the GPU/ADSP firmware from Windows.

Later changes: `nixos-rebuild switch --flake /etc/nixos#laptop` on the
laptop, or `--target-host` from another machine. A newer release: change
the tag in `flake.nix`, `nix flake update dellimg`, rebuild.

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
- `templates/default/`: the start of a configuration of your own
  (`nix flake init -t`), with this flake as an input at a release tag.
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
