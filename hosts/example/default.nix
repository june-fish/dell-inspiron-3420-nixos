# A minimal system for this laptop, as a starting point. The hardware module
# (nixosModules.default) does the machine-specific work; everything here is
# ordinary NixOS. Adjust the file systems to your installation. For a flake
# of your own that takes this module from a release tag and installs on the
# laptop itself (native kernel from the binary cache): templates/default and
# the README.
{ ... }:
{
  # Build the kernel on an x86_64 machine (cross-compiled) instead of on the
  # laptop; drop this to build it natively.
  hardware.dell-inspiron-14-3420.kernel.buildPlatform = "x86_64-linux";

  networking.hostName = "dell3420";
  networking.networkmanager.enable = true;

  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
  };
  # The boot loader (GRUB, installed by the hardware module) lives here.
  fileSystems."/boot" = {
    device = "/dev/disk/by-label/DELLBOOT";
    fsType = "vfat";
  };

  services.xserver.enable = true;
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

  users.users.me = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
    ];
  };

  system.stateVersion = "26.05";
}
