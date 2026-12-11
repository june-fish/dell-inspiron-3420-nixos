# Fixes for nixpkgs packages that fail to cross-compile (x86_64 -> aarch64).
# Only the fully cross-built images need these; the installed system is
# native.
final: prev: {
  # writePython3's flake8 check is a host-platform writeDash script, so cross
  # builds try to exec aarch64 dash on x86 (Exec format error). Hits
  # btrfs-scrub-maybe-cancel from services.btrfs.autoScrub. Skip the lint
  # when cross-compiling.
  writers = prev.writers // {
    writePython3 =
      name: args:
      prev.writers.writePython3 name (
        args // { doCheck = prev.stdenv.buildPlatform == prev.stdenv.hostPlatform; }
      );
    writePython3Bin = name: final.writers.writePython3 "/bin/${name}";
  };
}
