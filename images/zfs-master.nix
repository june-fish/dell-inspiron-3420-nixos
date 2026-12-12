# OpenZFS from a pinned development commit, because 2.4.4 (nixpkgs) refuses
# kernel 7.3. Used as:  import ./zfs-master.nix pkgs.zfs_2_4            (userland)
#                       import ./zfs-master.nix kernelPackages.zfs_2_4  (module)
zfs:
zfs.overrideAttrs (o: {
  src = builtins.fetchTarball {
    url = "https://github.com/openzfs/zfs/archive/b060bcb1d0148bb51a6c75142d5212ccd1824294.tar.gz";
  };
  patches = [ ];
  # nixpkgs' postPatch uses --replace-fail patterns that no longer match on
  # master; these are the ones the install step cannot do without (the
  # replacements are nixpkgs', pkgs/os-specific/linux/zfs/generic.nix, MIT).
  postPatch = ''
    patchShebangs scripts
    sed -i "s|/usr/lib/modules-load.d|$out/etc/modules-load.d|" config/user-systemd.m4
    sed -i "s|\$sysconfdir/init.d|$out/etc/init.d|; s|/etc/default|$out/etc/default|" config/zfs-build.m4
    sed -i "s|/usr/share/initramfs-tools|$out/usr/share/initramfs-tools|" contrib/initramfs/Makefile.am
    sed -i "s|curl-config --built-shared|true|" config/user-libfetch.m4
    sed -i "s|bashcompletiondir=/etc/bash_completion.d|bashcompletiondir=$out/share/bash-completion/completions|" config/zfs-build.m4
  '';
  configureFlags = (o.configureFlags or [ ]) ++ [ "--enable-linux-experimental" ];
  doCheck = false;
  doInstallCheck = false;
})
