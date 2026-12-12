# Device tree and boot loader.
#
# Booting is done by a small GRUB on its own FAT partition (/boot, the
# EFI system partition), because the device tree must be loaded by the boot
# loader and nothing else has been shown to keep the firmware display alive
# on this machine. Each system has its device tree at $toplevel/dell-dtb.
{
  config,
  lib,
  pkgs,
  dellKernelSource,
  ...
}:
let
  cfg = config.hardware.dell-inspiron-14-3420;
  grubEfi = pkgs.runCommand "dell-grub-efi" { nativeBuildInputs = [ pkgs.grub2_efi ]; } ''
    mkdir -p $out
    grub-mkimage \
      --directory=${pkgs.grub2_efi}/lib/grub/arm64-efi \
      --format=arm64-efi --prefix=/EFI/dell-linux \
      --output=$out/grubaa64.efi \
      --config=${pkgs.writeText "dell-grub-early.cfg" ''
        search --no-floppy --file --set=root /EFI/dell-linux/marker
        set prefix=($root)/EFI/dell-linux
        configfile $prefix/grub.cfg
      ''} \
      part_gpt part_msdos fat normal boot linux fdt chain \
      configfile search search_fs_file echo test sleep loadenv efi_gop
  '';
  # Called by switch-to-configuration with the new system's store path.
  # Keeps the kernel, initrd and device tree of the two newest generations
  # on the FAT partition. GRUB has no working keyboard here, so the menu
  # alternates like the live image did: if a boot never reaches the point
  # where dell-boot-ok clears the flag, the next power-on takes the older
  # generation.
  installHook = pkgs.writeShellScript "dell-install-bootloader" ''
    set -euo pipefail
    export PATH=${
      lib.makeBinPath (
        with pkgs;
        [
          coreutils
          gnused
          gnugrep
          grub2_efi
          findutils
        ]
      )
    }
    new=$1
    esp=/boot
    d=$esp/EFI/dell-linux
    mkdir -p "$d"
    touch "$d/marker"
    cp ${grubEfi}/grubaa64.efi "$d/grubaa64.efi.new" && mv "$d/grubaa64.efi.new" "$d/grubaa64.efi"

    gens=$(ls -d /nix/var/nix/profiles/system-*-link 2>/dev/null | sed 's/.*system-\([0-9]*\)-link/\1/' | sort -n | tail -n 2 | tac || true)
    entries=()
    add() { # name, toplevel
      local name=$1 top=$2 k i
      k=$(basename "$(dirname "$(readlink -f "$top/kernel")")")
      i=$(basename "$(dirname "$(readlink -f "$top/initrd")")")
      [ -e "$d/$k.Image" ] || cp "$top/kernel" "$d/$k.Image"
      [ -e "$d/$i.initrd" ] || cp "$top/initrd" "$d/$i.initrd"
      cp "$top/dell-dtb" "$d/$name.dtb"
      keep+=("$k.Image" "$i.initrd" "$name.dtb")
      entries+=("menuentry 'NixOS $name' --id $name {
      echo 'Dell NixOS: $name'
      linux /EFI/dell-linux/$k.Image init=$top/init $(cat "$top/kernel-params")
      devicetree /EFI/dell-linux/$name.dtb
      initrd /EFI/dell-linux/$i.initrd
    }")
    }
    keep=(marker grubaa64.efi grub.cfg grubenv deadman)
    add current "$new"
    for g in $gens; do
      t=$(readlink -f /nix/var/nix/profiles/system-$g-link)
      [ "$t" = "$(readlink -f "$new")" ] && continue
      add previous "$t"
      break
    done

    {
      echo 'set timeout=3'
      echo 'terminal_output console'
      echo 'set gfxpayload=keep'
      echo 'load_env'
      if [ "''${#entries[@]}" -gt 1 ]; then
        echo 'if [ "$pending" = "1" ]; then set default=previous; else set default=current; fi'
        echo 'set pending=1'
        echo 'save_env pending'
      else
        echo 'set default=current'
      fi
      printf '%s\n' "''${entries[@]}"
      echo "menuentry 'Windows' --id windows {"
      echo '  search --no-floppy --file --set=win /EFI/Microsoft/Boot/bootmgfw.efi'
      echo '  chainloader ($win)/EFI/Microsoft/Boot/bootmgfw.efi'
      echo '}'
    } > "$d/grub.cfg.new"
    grub-script-check "$d/grub.cfg.new"
    mv "$d/grub.cfg.new" "$d/grub.cfg"
    [ -e "$d/grubenv" ] || grub-editenv "$d/grubenv" create
    grub-editenv "$d/grubenv" set pending=0

    for f in "$d"/*; do
      b=$(basename "$f"); ok=
      for k in "''${keep[@]}"; do [ "$b" = "$k" ] && ok=1; done
      [ -n "$ok" ] || rm -f "$f"
    done
    sync
  '';
in
lib.mkMerge [
  {
    hardware.dell-inspiron-14-3420.deviceTrees = import ../../usb-test {
      pkgs = cfg.kernelPkgs;
      kernelSource = dellKernelSource;
    };

    # The boot loader loads the device tree, not the kernel's own copies.
    hardware.deviceTree.enable = lib.mkForce false;
    system.systemBuilderCommands = ''
      ln -s ${cfg.deviceTrees}/${cfg.deviceTree} $out/dell-dtb
    '';
  }

  (lib.mkIf cfg.bootloader.enable {
    boot.loader.grub.enable = false;
    boot.loader.external = {
      enable = true;
      inherit installHook;
    };

    # A boot that gets this far is good: tell GRUB not to fall back next time.
    systemd.services.dell-boot-ok = {
      description = "Mark this boot as good for the GRUB fallback";
      wantedBy = [ "multi-user.target" ];
      after = [ "multi-user.target" ];
      path = [
        pkgs.grub2_efi
        pkgs.iproute2
        pkgs.coreutils
      ];
      serviceConfig.Type = "oneshot";
      script = ''
        sleep 60
        # A test boot (deadman marker present) only counts as good once it is
        # reachable: a tree that boots to the login screen without any network
        # device must not clear the fallback, or the next boot repeats it (the
        # OSI cluster-idle tree did that on 2026-10-16 and needed a hand).
        if [ -e /boot/EFI/dell-linux/deadman ]; then
          for i in $(seq 1 24); do
            ip route show default | grep -q . && break
            sleep 10
          done
          ip route show default | grep -q . || { echo "test boot without network: leaving the fallback armed"; exit 0; }
        fi
        # No CMA pool means no picture (kernel.nix, cma=): not a good boot.
        # The next power-on then takes the older generation.
        if grep -q 'cma=' /proc/cmdline && grep -q '^CmaTotal: *0 kB' /proc/meminfo; then
          echo "CMA pool was not reserved (no display memory): leaving the fallback armed"
          exit 0
        fi
        grub-editenv /boot/EFI/dell-linux/grubenv set pending=0
      '';
    };
  })
]
