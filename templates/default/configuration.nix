# The machine-specific work (kernel, device tree, boot loader, firmware,
# power management) is done by the hardware module; this file is ordinary
# NixOS. Options of the module: hardware.dell-inspiron-14-3420.* (README).
{ ... }:
{
  # The kernel comes prebuilt from the project's binary cache when the
  # nixpkgs input follows dellimg's (flake.nix). Keep the cache configured
  # so that later rebuilds find it too.
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    extra-substituters = [ "https://dell-inspiron-3420-nixos.cachix.org" ];
    extra-trusted-public-keys = [
      "dell-inspiron-3420-nixos.cachix.org-1:+KUXUAhld8Ek8CHvR2RptbMZHHdZjhTlEWRYXCfEQqk="
    ];
  };

  networking.hostName = "dell3420";
  networking.networkmanager.enable = true;

  # The file systems made in the install steps (README): adjust to yours.
  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
  };
  # The boot loader (GRUB, installed by the hardware module) lives here.
  fileSystems."/boot" = {
    device = "/dev/disk/by-label/DELLBOOT";
    fsType = "vfat";
    options = [ "umask=0077" ];
  };

  services.xserver.enable = true;
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

  # Set a password with `nixos-enter --root /mnt -c 'passwd me'` after
  # nixos-install, or give hashedPassword / openssh keys here.
  users.users.me = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
    ];
  };

  # The NixOS release this configuration was first installed with; do not
  # change it later (see the option's documentation).
  system.stateVersion = "26.05";
}
