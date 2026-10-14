# Installed NixOS for the Dell Inspiron 14 3420 (dual boot next to Windows).
#
# Userland is native aarch64 from cache.nixos.org; only the kernel is the
# cross-built one the live image uses (same derivation, built on the x86
# host). Booting is done by a small GRUB on its own FAT partition, because
# the device tree must be loaded by the boot loader and nothing else has
# been shown to keep the firmware display alive on this machine.
{ config, lib, pkgs, crossPkgs, customKernel, kernelSource, ... }:
let
  usbDtbs = import ./usb-test { pkgs = crossPkgs; inherit kernelSource; };
  dtbName = "sc8180xp-dell-thermal.dtb";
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
    export PATH=${lib.makeBinPath (with pkgs; [ coreutils gnused gnugrep grub2_efi findutils ])}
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
    keep=(marker grubaa64.efi grub.cfg grubenv)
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
in {
  networking.hostName = "dell3420";
  system.stateVersion = "26.05";
  nixpkgs.hostPlatform = "aarch64-linux";
  nixpkgs.config.allowUnfree = true;

  boot.kernelPackages = customKernel;
  boot.kernelParams = [
    "console=tty0"
    "clk_ignore_unused"
    "pd_ignore_unused"
    "cpuidle.off=1"
    "acpi=off"
    "pcie_aspm=off"
    "usbcore.autosuspend=-1"
    "msm.separate_gpu_kms=1"
    "modprobe.blacklist=msm,qcom_q6v5_pas"
  ];
  boot.initrd.includeDefaultModules = false;
  boot.initrd.availableKernelModules = [
    "nvme" "phy_qcom_qmp_pcie" "ext4" "vfat" "nls_cp437" "nls_iso8859_1"
    "i2c_qcom_geni" "i2c_hid_of" "hid_multitouch" "usb_storage" "uas" "sd_mod"
  ];
  boot.initrd.kernelModules = [ "phy_qcom_qmp_pcie" "nvme" ];
  hardware.deviceTree.enable = lib.mkForce false;
  system.systemBuilderCommands = ''
    ln -s ${usbDtbs}/${dtbName} $out/dell-dtb
  '';

  boot.loader.grub.enable = false;
  boot.loader.external = {
    enable = true;
    installHook = installHook;
  };

  fileSystems."/" = { device = "/dev/disk/by-label/nixos"; fsType = "ext4"; };
  fileSystems."/boot" = { device = "/dev/disk/by-label/DELLBOOT"; fsType = "vfat"; options = [ "umask=0077" ]; };
  zramSwap.enable = true;
  # The APSS watchdog (in the device tree since the thermal tree): systemd
  # feeds it, a hung system or a hung shutdown resets. Hardware maximum 32 s.
  systemd.settings.Manager.RuntimeWatchdogSec = "20s";
  systemd.settings.Manager.RebootWatchdogSec = "30s";

  # A boot that gets this far is good: tell GRUB not to fall back next time.
  systemd.services.dell-boot-ok = {
    description = "Mark this boot as good for the GRUB fallback";
    wantedBy = [ "multi-user.target" ];
    after = [ "multi-user.target" ];
    path = [ pkgs.grub2_efi ];
    serviceConfig.Type = "oneshot";
    script = ''
      sleep 60
      grub-editenv /boot/EFI/dell-linux/grubenv set pending=0
    '';
  };

  hardware.firmware = [
    (pkgs.runCommand "dell-3420-firmware" { } ''
      src=${pkgs.linux-firmware}/lib/firmware
      mkdir -p $out/lib/firmware
      cd $src
      shopt -u nullglob
      for f in ath11k/QCA6390 qca/htbtfw20.tlv* qca/htnv20.bin* rtl_nic/rtl8156* qcom/a630_sqe.fw* qcom/a640_gmu.bin*; do
        [ -e "$f" ] || { echo "missing firmware: $f" >&2; exit 1; }
        cp -rL --parents "$f" $out/lib/firmware/
        chmod -R u+w $out/lib/firmware
      done
      cp ${./firmware/ath11k-QCA6390-hw2.0-board.bin} $out/lib/firmware/ath11k/QCA6390/hw2.0/board.bin
    '')
  ];
  hardware.graphics.enable = true;

  # Same job as in the live image: the zap shader exists only in the Windows
  # driver store. Runs before the display manager so GNOME finds the GPU.
  systemd.services.dell-gpu-firmware = {
    description = "Fetch the GPU zap shader from the Windows partition and load msm";
    wantedBy = [ "multi-user.target" ];
    before = [ "display-manager.service" ];
    path = with pkgs; [ coreutils util-linux findutils kmod ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = ''
      dev=$(lsblk -rno PATH,FSTYPE,LABEL | while read -r p t l; do
        if [ "$t" = ntfs ] && [ "$l" = OS ]; then echo "$p"; break; fi; done) || true
      if [ -z "$dev" ]; then echo "no Windows partition found"; exit 0; fi
      mkdir -p /run/dell-win /run/dell-fw
      mount -t ntfs3 -o ro "$dev" /run/dell-win
      trap 'umount /run/dell-win 2>/dev/null || true' EXIT
      zap=$(find /run/dell-win/Windows/System32/DriverStore/FileRepository -maxdepth 2 -ipath '*qcdx8180*' -name qcdxkmsuc8180.mbn | head -n 1)
      if [ -z "$zap" ]; then echo "qcdxkmsuc8180.mbn not found"; exit 0; fi
      cp -rL /run/current-system/firmware/. /run/dell-fw/
      chmod -R u+w /run/dell-fw
      mkdir -p /run/dell-fw/qcom/sc8180x/DELL/3420
      cp "$zap" /run/dell-fw/qcom/sc8180x/DELL/3420/qcdxkmsuc8180.mbn
      # The ADSP (battery, charging, USB-C) is not started by firmware on this
      # machine; Linux loads it. Its image is only in the Windows driver store.
      adsp=$(find /run/dell-win/Windows/System32/DriverStore/FileRepository -maxdepth 2 -ipath '*qcsubsys_ext_adsp8180*' -name qcadsp8180.mbn | head -n 1)
      if [ -n "$adsp" ]; then cp "$adsp" /run/dell-fw/qcom/sc8180x/DELL/3420/qcadsp8180.mbn; fi
      umount /run/dell-win || true
      echo -n /run/dell-fw > /sys/module/firmware_class/parameters/path
      modprobe msm
      # Only does anything when the device tree enables remoteproc@17300000.
      if [ -e /run/dell-fw/qcom/sc8180x/DELL/3420/qcadsp8180.mbn ]; then modprobe qcom_q6v5_pas || true; fi
    '';
  };

  services.xserver.enable = true;
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;
  networking.networkmanager.enable = true;
  services.openssh.enable = true;
  services.logind.settings.Login.HandleLidSwitch = "ignore";
  # Suspend is untested on this machine and nothing can wake it remotely.
  # GNOME suspends an idle session after 15 minutes by default, which took
  # the laptop off the network during the first GNOME test. Refuse every
  # sleep state system-wide until suspend/resume has been brought up.
  systemd.sleep.settings.Sleep = {
    AllowSuspend = "no";
    AllowHibernation = "no";
    AllowHybridSleep = "no";
    AllowSuspendThenHibernate = "no";
  };
  services.desktopManager.gnome.extraGSettingsOverrides = ''
    [org.gnome.settings-daemon.plugins.power]
    sleep-inactive-ac-type='nothing'
    sleep-inactive-battery-type='nothing'
    [org.gnome.desktop.session]
    idle-delay=uint32 0
  '';

  users.users.june = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" "video" ];
    initialPassword = "changeme";
    openssh.authorizedKeys.keyFiles = [ ./ssh-authorized-keys ];
  };
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./ssh-authorized-keys ];
  security.sudo.wheelNeedsPassword = false;
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  environment.systemPackages = with pkgs; [ efibootmgr usbutils pciutils dtc git vim mesa-demos glmark2 ];
}
