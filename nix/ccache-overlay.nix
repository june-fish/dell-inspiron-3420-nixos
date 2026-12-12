# ccache settings for kernel builds through pkgs.ccacheStdenv. The cache
# directory must exist on the build host and be in its Nix sandbox
# (programs.ccache.enable and nix.settings.extra-sandbox-paths on NixOS).
_final: prev: {
  ccacheWrapper = prev.ccacheWrapper.override {
    extraConfig = ''
      export CCACHE_DIR=/var/cache/ccache
      export CCACHE_UMASK=007
      export CCACHE_SLOPPINESS=random_seed
    '';
  };
}
