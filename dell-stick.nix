# The installed-system configuration, but with its root on the spare space of
# the USB boot stick instead of the SSD. A dry run of the real install (and
# the GNOME test) that leaves the SSD untouched.
#
# The stick is a FAT superfloppy with no partition table, so the root is an
# ext4 filesystem written 4 GiB into the device (the FAT filesystem ends at
# ~0.6 GiB, the raw log area sits at 2.0-2.2 GiB) and reached through a loop
# device with an offset.
{ config, lib, pkgs, crossPkgs, kernelSource, ... }:
let
  usbDtbs = import ./usb-test { pkgs = crossPkgs; inherit kernelSource; };
  offset = 4 * 1024 * 1024 * 1024;        # bytes
  size = 60 * 1024 * 1024 * 1024;
in {
  imports = [ ./dell-system.nix ];

  fileSystems = lib.mkForce {
    "/" = { device = "/dev/loop7"; fsType = "ext4"; };
  };
  boot.loader.external.installHook = lib.mkForce (pkgs.writeShellScript "dell-stick-no-bootloader" ''
    echo "stick test system: boot files are copied to the stick's FAT by hand"
  '');
  systemd.services.dell-boot-ok.enable = lib.mkForce false;

  boot.initrd.systemd.enable = true;
  boot.initrd.systemd.initrdBin = [ pkgs.util-linux ];
  boot.initrd.systemd.services.dell-stick-loop = {
    description = "Attach the stick's root filesystem (loop with offset)";
    wantedBy = [ "initrd.target" ];
    before = [ "sysroot.mount" "systemd-fsck-root.service" ];
    requiredBy = [ "sysroot.mount" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = ''
      for i in $(seq 1 60); do
        [ -b /dev/disk/by-label/DELLLIVE ] && break
        sleep 1
      done
      losetup -o ${toString offset} --sizelimit ${toString size} /dev/loop7 /dev/disk/by-label/DELLLIVE
    '';
  };
  boot.initrd.systemd.services.dell-initrd-deadline = {
    # Nobody may be at the machine: if the initrd has not handed over after
    # four minutes, reboot, and the stick's alternating menu brings back the
    # live system.
    description = "Reboot if the initrd gets stuck";
    wantedBy = [ "sysinit.target" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig.Type = "simple";
    script = ''
      sleep 240
      echo b > /proc/sysrq-trigger
    '';
  };
  # (cma, kms_no_iommu, sysrq come from dell-system.nix; it also sets
  # dell.dt=ssd, which comes first, so `grep dell.dt=stick` still matches.)
  boot.kernelParams = [ "dell.dt=stick" ];
  # SSD-only parts of dell-system.nix.
  services.btrfs.autoScrub.enable = lib.mkForce false;
  services.tailscale.enable = lib.mkForce false;

  # Native display: msm drives the panel (kms_no_iommu, CMA scanout). The
  # display tree, not the ADSP one: this system's root is on the USB stick,
  # and the stick drops off USB when the ADSP starts.
  # (mkAfter: replaces only the dell-dtb link that dell-system.nix made;
  # mkForce would drop every other builder command, kernel and initrd too.)
  system.systemBuilderCommands = lib.mkAfter ''
    ln -sfn ${usbDtbs}/sc8180xp-dell-display.dtb $out/dell-dtb
  '';

  # Same idea after the hand-over: no default route after six minutes means
  # nobody can reach the machine, so go back to the live system.
  systemd.services.dell-stick-deadman = {
    description = "Reboot if the network never comes up";
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.iproute2 pkgs.coreutils ];
    serviceConfig.Type = "simple";
    script = ''
      sleep 360
      if ! ip route show default | grep -q .; then
        echo "no default route; rebooting to the live system"
        systemctl reboot
      fi
    '';
  };

  # So a GNOME session starts with nobody at the keyboard.
  services.displayManager.autoLogin = { enable = true; user = "june"; };
  services.gnome.gnome-initial-setup.enable = false;
}
