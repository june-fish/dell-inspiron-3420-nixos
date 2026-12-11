# ISO-specific DT handoff and RAM-only diagnostics. No board peripherals assumed.
{ config, lib, pkgs, kernelSource, ... }:
let
  usbDtb = import ../usb-test { inherit pkgs kernelSource; };
  # The USB tree enables the shared apps SMMU. Keep unmatched firmware-owned
  # streams in bypass so probing it does not cut off the still-active GOP scanout.
  # USB itself has an explicit SID and still receives a translated DMA domain.
  # This deliberately relaxes the kernel's secure default for bring-up only.
  usbParams = lib.concatStringsSep " " (config.boot.kernelParams ++ [ "arm-smmu.disable_bypass=0" ]);
  dtbName = "sc8180xp-dell-inspiron-14-3420.dtb";
  dtb = "${config.hardware.deviceTree.package}/qcom/${dtbName}";
  kernel = "${config.boot.kernelPackages.kernel}/${config.system.boot.loader.kernelFile}";
  initrd = "${config.system.build.initialRamdisk}/${config.system.boot.loader.initrdFile}";
  params = lib.concatStringsSep " " config.boot.kernelParams;
  # Paths in this text refer to files on the ISO, not runtime store closures.
  # contents/storeContents below retain the actual build dependencies.
  grubConfig = pkgs.writeText "dell-boot-probe-grub.cfg" (builtins.unsafeDiscardStringContext ''
    search --no-floppy --file --set=root /EFI/dell-boot-probe
    set timeout=10
    set default=dell-dependencies-only
    terminal_output console
    set gfxpayload=keep

    menuentry 'Dell: DT initramfs boot log (camera capture)' {
      echo 'Loading kernel, Dell DTB and diagnostic initramfs...'
      linux /boot/${kernel} init=${config.system.build.toplevel}/init ${params}
      devicetree /boot/dtb/${dtbName}
      initrd /boot/${initrd}
    }
    menuentry 'Dell: DT boot log, one CPU (SMP troubleshooting)' {
      linux /boot/${kernel} init=${config.system.build.toplevel}/init ${params} maxcpus=1
      devicetree /boot/dtb/${dtbName}
      initrd /boot/${initrd}
    }
    menuentry 'Dell: EXPERIMENTAL USB-A host diagnostics' --id dell-usb-test {
      linux /boot/${kernel} init=${config.system.build.toplevel}/init ${usbParams} usbcore.autosuspend=-1 dell.usbtest=1
      devicetree /boot/dtb/sc8180xp-dell-usb.dtb
      initrd /boot/${initrd}
    }
    menuentry 'Dell: ISOLATION dependencies only (no USB controller)' --id dell-dependencies-only {
      linux /boot/${kernel} init=${config.system.build.toplevel}/init ${usbParams} usbcore.autosuspend=-1 dell.usbtest=1
      devicetree /boot/dtb/sc8180xp-dell-no-controller.dtb
      initrd /boot/${initrd}
    }
    menuentry 'Dell: EXPERIMENTAL USB-A diagnostics (no keep_bootcon)' {
      linux /boot/${kernel} init=${config.system.build.toplevel}/init ${lib.concatStringsSep " " ((lib.filter (p: p != "keep_bootcon") config.boot.kernelParams) ++ [ "arm-smmu.disable_bypass=0" ])} usbcore.autosuspend=-1 dell.usbtest=1
      devicetree /boot/dtb/sc8180xp-dell-usb.dtb
      initrd /boot/${initrd}
    }
    menuentry 'Dell: EXPERIMENTAL USB-A initramfs shell' {
      linux /boot/${kernel} init=${config.system.build.toplevel}/init ${usbParams} usbcore.autosuspend=-1 dell.usbtest=1 dell.usbshell=1
      devicetree /boot/dtb/sc8180xp-dell-usb.dtb
      initrd /boot/${initrd}
    }
    menuentry 'Dell: EXPERIMENTAL USB-A normal NixOS boot' {
      linux /boot/${kernel} init=${config.system.build.toplevel}/init ${usbParams} usbcore.autosuspend=-1 dell.bootprobe=continue
      devicetree /boot/dtb/sc8180xp-dell-usb.dtb
      initrd /boot/${initrd}
    }
    menuentry 'Dell: continue normal NixOS boot (requires working storage DT)' {
      linux /boot/${kernel} init=${config.system.build.toplevel}/init ${params} dell.bootprobe=continue
      devicetree /boot/dtb/${dtbName}
      initrd /boot/${initrd}
    }
  '');
  # The stock ISO generator currently neither copies the DTB nor invokes
  # devicetree. Its boot.loader.grub.extraEntries option is not used either.
  # Supply both EFI contents and the El Torito FAT image explicitly.
  efi = pkgs.runCommand "dell-boot-probe-efi" {
    nativeBuildInputs = [ pkgs.buildPackages.grub2_efi ];
  } ''
    mkdir -p $out/EFI/BOOT
    touch $out/EFI/dell-boot-probe
    cp ${grubConfig} $out/EFI/BOOT/grub.cfg
    grub-script-check $out/EFI/BOOT/grub.cfg
    grub-mkimage \
      --directory=${pkgs.grub2_efi}/lib/grub/arm64-efi \
      --format=arm64-efi --prefix=/EFI/BOOT \
      --output=$out/EFI/BOOT/BOOTAA64.EFI \
      --config=${pkgs.writeText "dell-grub-early.cfg" ''
        search --no-floppy --file --set=root /EFI/dell-boot-probe
        set prefix=($root)/EFI/BOOT
        configfile $prefix/grub.cfg
      ''} \
      part_gpt part_msdos fat iso9660 normal boot linux fdt \
      configfile search search_fs_file echo test sleep loadenv efi_gop
  '';
  efiImage = pkgs.runCommand "dell-boot-probe-efi.img" {
    nativeBuildInputs = with pkgs.buildPackages; [ dosfstools mtools ];
  } ''
    truncate -s 16M $out
    mkfs.vfat --invariant -i 44454C4C -n DELLBOOT $out
    # Keep the search marker ONLY on the ISO filesystem. Otherwise GRUB may
    # select this tiny FAT partition, which has no kernel/initrd/DTB.
    mmd -i $out ::/EFI
    mcopy -s -i $out ${efi}/EFI/BOOT ::/EFI/
    fsck.vfat -vn $out
  '';
in {
  boot.kernelParams = [
    "earlycon=efifb"
    "console=tty0"
    "keep_bootcon"
    "ignore_loglevel"
    "log_buf_len=8M"
    "efi=debug"
    "panic=0"
    "clk_ignore_unused"
    "pd_ignore_unused"
    "cpuidle.off=1"
  ];
  boot.consoleLogLevel = 8;
  boot.plymouth.enable = lib.mkForce false;
  # The legacy initrd hook runs before waiting for a root device. Make this
  # explicit: installation images now default to a systemd initrd.
  boot.initrd.systemd.enable = lib.mkForce false;
  boot.initrd.preDeviceCommands = lib.mkBefore (builtins.readFile ../usb-test/probe.sh + "\n" + builtins.readFile ../boot-probe.sh);

  isoImage.contents = lib.mkForce [
    { source = kernel; target = "/boot/${kernel}"; }
    { source = initrd; target = "/boot/${initrd}"; }
    { source = dtb; target = "/boot/dtb/${dtbName}"; }
    { source = "${usbDtb}/sc8180xp-dell-usb.dtb"; target = "/boot/dtb/sc8180xp-dell-usb.dtb"; }
    { source = "${usbDtb}/sc8180xp-dell-no-controller.dtb"; target = "/boot/dtb/sc8180xp-dell-no-controller.dtb"; }
    { source = "${efi}/EFI"; target = "/EFI"; }
    { source = efiImage; target = "/boot/efi.img"; }
  ];
  isoImage.makeBiosBootable = false;
  isoImage.makeEfiBootable = true;
  isoImage.makeUsbBootable = true;
  isoImage.grubTheme = null;
  isoImage.appendToMenuLabel = " Dell DT boot probe";

  # Useful independent build targets: check the bootloader before building ISO.
  system.build.dellUsbDtb = usbDtb;
  system.build.dellProbeEfi = efi;
  system.build.dellProbeGrubConfig = grubConfig;
}
