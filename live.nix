# Full NixOS live system for the Dell Inspiron 14 3420, booted entirely from
# RAM. The boot stick sits on a USB-C controller that this device tree does not
# describe, so Linux cannot read it: GRUB (using firmware USB) loads the kernel
# and one large initrd that already contains the squashfs store, exactly like
# a netboot. Only the USB-A port (keyboard, hub, network dongle) is live.
{ config, lib, pkgs, modulesPath, kernelSource, ... }:
let
  usbDtbs = import ./usb-test { inherit pkgs kernelSource; };
  # The one configuration that enumerated a keyboard with the panel alive
  # (USB-A since dellboot25, Type-C since the first live boots). See BOOT-RESULTS.md.
  dtbName = "sc8180xp-dell-usbc.dtb";
  grubEfi = config.system.build.dellLiveEfi;
  kernel = config.boot.kernelPackages.kernel;
  kernelId = builtins.substring 0 8 (baseNameOf kernel);
  params = lib.concatStringsSep " " config.boot.kernelParams;
  init = "init=${config.system.build.toplevel}/init";
  # No keyboard works in GRUB, so the menu cannot be driven by hand. Alternate
  # on every power-on between the device tree under test and the last one known
  # to work, so a bad experiment costs one power cycle, not a reflash.
  testDtb = "sc8180xp-dell-pcie.dtb";
  liveEntry = id: title: dtb: extra: ''
    menuentry '${title}' --id ${id} {
      echo 'Dell live NixOS: ${id}, device tree ${dtb}, kernel ${kernelId}'
      echo 'Loading kernel and a large initrd; this can take a minute or two...'
      linux /boot/Image ${init} ${params} dell.dt=${id}${extra}
      devicetree /boot/dtb/${dtb}
      initrd /boot/initrd
    }
  '';
  grubConfig = pkgs.writeText "dell-live-grub.cfg" (builtins.unsafeDiscardStringContext ''
    set timeout=3
    terminal_output console
    set gfxpayload=keep

    load_env
    if [ "$rotate" = "1" ]; then
      set default=known-good
      set rotate=0
    else
      set default=test
      set rotate=1
    fi
    save_env rotate

    ${liveEntry "test" "Dell live NixOS, device tree under test" testDtb ""}
    ${liveEntry "known-good" "Dell live NixOS, known-good device tree (USB-A + USB-C)" dtbName ""}
    ${liveEntry "test-verbose" "Dell live NixOS, test device tree, verbose" testDtb " keep_bootcon ignore_loglevel"}
  '');
in {
  imports = [ "${modulesPath}/installer/netboot/netboot-minimal.nix" ];

  networking.hostName = "dell3420";

  boot.kernelParams = [
    "earlycon=efifb"
    "console=tty0"
    "log_buf_len=8M"
    "panic=0"
    # Linux must not switch off anything firmware left on: nothing in this DT
    # describes the display, and it is still scanning out the GOP framebuffer.
    "clk_ignore_unused"
    "pd_ignore_unused"
    "cpuidle.off=1"
    "acpi=off"
    "usbcore.autosuspend=-1"
  ];
  boot.consoleLogLevel = 7;
  boot.plymouth.enable = lib.mkForce false;
  boot.supportedFilesystems = lib.mkForce [ "btrfs" "ext4" "f2fs" "ntfs" "vfat" "xfs" ];
  hardware.deviceTree.enable = lib.mkForce false;
  # linux-firmware would roughly double the initrd GRUB has to read over
  # firmware USB. USB Ethernet and phone tethering need none of it.
  hardware.enableRedistributableFirmware = lib.mkForce false;
  hardware.enableAllHardware = lib.mkForce false;
  boot.initrd.availableKernelModules = lib.mkForce [ "squashfs" "overlay" ];
  documentation.enable = lib.mkForce false;

  # Remote access once any USB network device comes up (DHCP is on by default).
  services.openssh.enable = true;
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./ssh-authorized-keys ];
  users.users.nixos.openssh.authorizedKeys.keyFiles = [ ./ssh-authorized-keys ];
  environment.systemPackages = with pkgs; [ usbutils pciutils dtc ethtool iw ];
  services.getty.helpLine = lib.mkAfter ''

    Dell 3420 live system. Only the USB-A port works. Plug a USB Ethernet
    adapter or a tethering phone in through a hub, then run `ip -br a`.
    sshd is running; root and nixos accept the baked-in SSH keys.
  '';

  system.build.dellLiveEfi = pkgs.runCommand "dell-live-efi" {
    nativeBuildInputs = [ pkgs.buildPackages.grub2_efi ];
  } ''
    mkdir -p $out/EFI/BOOT
    grub-mkimage \
      --directory=${pkgs.grub2_efi}/lib/grub/arm64-efi \
      --format=arm64-efi --prefix=/EFI/BOOT \
      --output=$out/EFI/BOOT/BOOTAA64.EFI \
      --config=${pkgs.writeText "dell-live-early.cfg" ''
        search --no-floppy --file --set=root /EFI/dell-live
        set prefix=($root)/EFI/BOOT
        configfile $prefix/grub.cfg
      ''} \
      part_gpt part_msdos fat normal boot linux fdt \
      configfile search search_fs_file echo test sleep loadenv efi_gop
  '';

  # Raw FAT superfloppy, the same layout the fast probe boots from.
  system.build.dellLiveImage = pkgs.runCommand "dell-live-nixos.img" {
    nativeBuildInputs = with pkgs.buildPackages; [ dosfstools mtools grub2_efi ];
  } ''
    mkdir -p efi/EFI/BOOT efi/boot/dtb
    cp ${grubEfi}/EFI/BOOT/BOOTAA64.EFI efi/EFI/BOOT/
    cp ${grubConfig} efi/EFI/BOOT/grub.cfg
    grub-script-check efi/EFI/BOOT/grub.cfg
    touch efi/EFI/dell-live
    cp ${kernel}/Image efi/boot/Image
    cp ${usbDtbs}/${dtbName} ${usbDtbs}/${testDtb} efi/boot/dtb/
    grub-editenv efi/EFI/BOOT/grubenv create
    grub-editenv efi/EFI/BOOT/grubenv set rotate=0
    cp ${config.system.build.netbootRamdisk}/initrd efi/boot/initrd
    bytes=$(du -sb efi | cut -f1)
    mib=$(( (bytes + 1048575) / 1048576 + 48 ))
    truncate -s "''${mib}M" $out
    mkfs.vfat -F 32 -S 512 --invariant -i 44454C4C -n DELLLIVE $out
    mcopy -s -i $out efi/* ::/
    fsck.vfat -vn $out
  '';
}
