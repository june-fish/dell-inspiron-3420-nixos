{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    dell-kernel = {
      url = ./linux;
      flake = false;
    };
    self.submodules = true;
  };
  outputs =
    {
      self,
      dell-kernel,
      nixpkgs,
      ...
    }:
    let
      pkgs = import nixpkgs {
        crossSystem = "aarch64-linux";
        localSystem = "x86_64-linux";
        config = {
          allowUnfree = true;
          allowUnsupportedSystem = true;
        };
        overlays = [
          (final: prev: {
            ccacheWrapper = prev.ccacheWrapper.override {
              extraConfig = ''
                export CCACHE_DIR=/var/cache/ccache
                export CCACHE_UMASK=007
                export CCACHE_SLOPPINESS=random_seed
              '';
            };
          })
        ];
      };
      customKernel = pkgs.linuxPackagesFor (
        pkgs.linux_latest.override {
          argsOverride = {
            src = dell-kernel;
            version = "7.3.0-rc6";
            modDirVersion = "7.3.0-rc6";
            stdenv = pkgs.ccacheStdenv;
            preConfigure = ''
              export NIX_CFLAGS_COMPILE="$(echo "$NIX_CFLAGS_COMPILE" | sed -e "s/-frandom-seed=[^-]*//")"
            '';
          };
        }
      );
    in
    {
      packages.x86_64-linux.default = self.nixosConfigurations.iso.config.system.build.isoImage;
      nixosConfigurations.iso = nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = { inherit pkgs; };
        modules = [
          (
            {
              lib,
              modulesPath,
              ...
            }:
            {
              nixpkgs.config.allowUnsupportedSystem = true;
              nixpkgs.hostPlatform.system = "aarch64-linux";
              nixpkgs.buildPlatform.system = "x86_64-linux";
              imports = [ "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix" ];
              boot.kernelPackages = customKernel;
              boot.kernelParams = [ "copytoram" ];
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
    };
}
