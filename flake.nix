{
  description = "NixOS on the Dell Inspiron 14 3420 (Qualcomm SC8180XP)";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    # linux/ is the dellimg-linux kernel tree.
    self.submodules = true;
  };

  outputs =
    { self, nixpkgs, ... }:
    let
      inherit (nixpkgs) lib;

      # Only the Linux checkout, so that changes to docs, device trees or
      # tools elsewhere in the repo do not invalidate a multi-hour kernel
      # build.
      kernelSource = builtins.path {
        path = ./linux;
        name = "dell-linux-source";
        filter = path: _type: !(lib.hasInfix "/.git" (toString path));
      };

      # Everything cross-compiled from x86_64: the live image and its
      # kernel. (The installed system is native,
      # with only its kernel and device trees cross-built; see
      # hardware.dell-inspiron-14-3420.kernel.buildPlatform.)
      crossPkgs = import nixpkgs {
        localSystem = "x86_64-linux";
        crossSystem = "aarch64-linux";
        config = {
          allowUnfree = true;
          allowUnsupportedSystem = true;
        };
        overlays = [
          (import ./nix/ccache-overlay.nix)
          (import ./nix/cross-fixes.nix)
        ];
      };
      crossKernel = crossPkgs.linuxPackagesFor (
        import ./nix/kernel.nix {
          pkgs = crossPkgs;
          src = kernelSource;
          ccache = true;
        }
      );

      # The same images built natively on aarch64 (CI, on GitHub's arm64
      # runners): the userland then comes from cache.nixos.org and only the
      # kernel and the image itself are built.
      nativePkgs = import nixpkgs {
        system = "aarch64-linux";
        config.allowUnfree = true;
      };
      nativeKernel = nativePkgs.linuxPackagesFor (
        import ./nix/kernel.nix {
          pkgs = nativePkgs;
          src = kernelSource;
        }
      );

      # The live images take the given package set as their pkgs.
      imageSystemWith =
        pkgs: kernelPackages: modules:
        lib.nixosSystem {
          system = "aarch64-linux";
          specialArgs = {
            inherit pkgs kernelSource;
          };
          modules = modules ++ [ { boot.kernelPackages = kernelPackages; } ];
        };
      imageSystem = imageSystemWith crossPkgs crossKernel;

      # Linting runs on either platform.
      lintSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      # The Nix files and shell scripts of this repository, without linux/.
      lintSource = builtins.path {
        path = ./.;
        name = "dellimg-lint-source";
        filter =
          path: type:
          if type == "directory" then
            path != toString ./linux
          else
            lib.hasSuffix ".nix" path || lib.hasSuffix ".sh" path || baseNameOf path == ".shellcheckrc";
      };

    in
    {
      # Hardware support, for importing into any NixOS configuration for this
      # laptop. See modules/dell-inspiron-14-3420/default.nix for the options.
      nixosModules = {
        dell-inspiron-14-3420 = import ./modules/dell-inspiron-14-3420 { inherit kernelSource; };
        default = self.nixosModules.dell-inspiron-14-3420;
      };

      nixosConfigurations = {
        # A minimal system using the hardware module.
        example = lib.nixosSystem {
          modules = [
            self.nixosModules.default
            ./hosts/example
          ];
        };
        # RAM-booted live image on the boot stick.
        live = imageSystem [ ./images/live.nix ];
        # The live image built natively, without SSH keys, Wi-Fi board file
        # or Tailscale secret: what CI builds and publishes.
        live-native = imageSystemWith nativePkgs nativeKernel [ ./images/live.nix ];
      };

      # nix build .#packages.aarch64-linux.live (on an aarch64 host)
      packages.aarch64-linux.live =
        self.nixosConfigurations.live-native.config.system.build.dellLiveImage;

      packages.x86_64-linux = {
        live = self.nixosConfigurations.live.config.system.build.dellLiveImage;
        usb-test-dtb = import ./usb-test {
          pkgs = crossPkgs;
          inherit kernelSource;
        };
        # Nothing references the cross-built userland once it is packed into
        # an image, so a garbage collection deletes it and the next build
        # recompiles it all. Keep `result-roots` pointing here to prevent
        # that.
        gc-roots = crossPkgs.buildPackages.linkFarm "dell-gc-roots" [
          {
            name = "live-system";
            path = self.nixosConfigurations.live.config.system.build.toplevel;
          }
          {
            name = "kernel";
            path = crossKernel.kernel;
          }
          {
            name = "cross-cc";
            path = crossPkgs.stdenv.cc;
          }
        ];
      };

      # nix flake init -t <this flake>: a configuration of your own that
      # imports nixosModules.default from a release tag (README).
      templates.default = {
        path = ./templates/default;
        description = "NixOS configuration for the Dell Inspiron 14 3420 using this flake's hardware module";
      };

      # nix fmt
      formatter = lib.genAttrs lintSystems (system: nixpkgs.legacyPackages.${system}.nixfmt-tree);

      # nix flake check: formatting, shellcheck, and the device trees with
      # the tests their build runs. (It also evaluates the NixOS
      # configurations above; it does not build them.)
      checks = lib.genAttrs lintSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          nixfmt = pkgs.runCommand "dellimg-nixfmt" { nativeBuildInputs = [ pkgs.nixfmt ]; } ''
            find ${lintSource} -name '*.nix' -exec nixfmt --check {} +
            touch $out
          '';
          shellcheck = pkgs.runCommand "dellimg-shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
            cd ${lintSource}
            find . -name '*.sh' -exec shellcheck {} +
            touch $out
          '';
          # The template's configuration evaluates against this checkout
          # (its flake.nix is the same module list with dellimg from a tag).
          template = pkgs.writeText "dellimg-template-drv" (
            builtins.unsafeDiscardStringContext
              (lib.nixosSystem {
                modules = [
                  self.nixosModules.default
                  ./templates/default/configuration.nix
                ];
              }).config.system.build.toplevel.drvPath
          );
          device-trees = import ./usb-test {
            pkgs = if system == "x86_64-linux" then crossPkgs else nativePkgs;
            inherit kernelSource;
          };
        }
      );
    };
}
