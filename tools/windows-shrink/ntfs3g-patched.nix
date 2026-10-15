# ntfs-3g with the "skip never-used all-zero MFT records" patch, cross-built
# for the Dell (aarch64) with the same nixpkgs and cross setup as the flake.
#   nix build -f tools/windows-shrink/ntfs3g-patched.nix
let
  nixpkgs = builtins.fetchTarball {
    url = "https://github.com/nixos/nixpkgs/archive/7c8764b7c7b09b34f632464276218ef9090eaa11.tar.gz";
    sha256 = "sha256-MWhktfFtFE8Jl7bf9Pkp7TR5MSdYCjCswSo0Gkb4ywc=";
  };
  pkgs = import nixpkgs {
    localSystem = {
      system = "x86_64-linux";
      config = "x86_64-unknown-linux-gnu";
    };
    crossSystem = {
      system = "aarch64-linux";
      config = "aarch64-unknown-linux-gnu";
    };
  };
in
pkgs.ntfs3g.overrideAttrs (o: {
  pname = "ntfs3g-dell";
  patches = (o.patches or [ ]) ++ [ ./ntfs-3g-skip-unused-zero-mft-records.patch ];
})
