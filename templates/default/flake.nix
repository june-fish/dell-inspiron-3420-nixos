# Your own NixOS configuration for the Dell Inspiron 14 3420, using the
# hardware module of dell-inspiron-3420-nixos. Created by
#   nix flake init -t "git+https://github.com/june-fish/dell-inspiron-3420-nixos?ref=refs/tags/v2026.12.0&submodules=1"
# or fetched from templates/default of a release tag (README, "Installing
# on the SSD").
# Edit configuration.nix, then install (README, "Installing on the SSD") or
# switch with `nixos-rebuild switch --flake .#laptop`.
{
  inputs = {
    # A release tag (see the repository's Releases page). submodules=1: the
    # kernel tree is a git submodule, which github: tarballs do not include.
    # To follow development instead, use ?ref=main&submodules=1.
    dellimg.url = "git+https://github.com/june-fish/dell-inspiron-3420-nixos?ref=refs/tags/v2026.12.0&submodules=1";
    # The nixpkgs the release was built with. With any other nixpkgs the
    # kernel is a different derivation, is not in the binary cache, and is
    # compiled on the laptop (hours).
    nixpkgs.follows = "dellimg/nixpkgs";
  };

  outputs =
    { nixpkgs, dellimg, ... }:
    {
      nixosConfigurations.laptop = nixpkgs.lib.nixosSystem {
        modules = [
          dellimg.nixosModules.default
          ./configuration.nix
        ];
      };
    };
}
