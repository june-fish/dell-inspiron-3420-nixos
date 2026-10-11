# Small raw FAT/UEFI USB image. No NixOS root filesystem or installer closure.
{ pkgs, kernel, baselineDtb, usbDtbs, grubEfi }:
let
  initrd = pkgs.runCommand "dell-fast-probe-initrd" {
    nativeBuildInputs = with pkgs.buildPackages; [ cpio gzip ];
  } ''
    mkdir -p tree/bin tree/dev tree/proc tree/sys tree/run
    cp ${pkgs.pkgsStatic.busybox}/bin/busybox tree/bin/busybox
    cp ${./fast-probe-init} tree/init
    chmod 755 tree/init tree/bin/busybox
    for cmd in sh mount mkdir cat echo sleep dmesg tail; do
      ln -s busybox tree/bin/$cmd
    done
    ( cd tree && find . -print0 | cpio --null -o -H newc 2>/dev/null ) | gzip -n -1 > $out
  '';
  grubConfig = pkgs.writeText "dell-fast-probe-grub.cfg" ''
    set timeout=5
    set default=hsphy0
    terminal_output console
    set gfxpayload=keep

    menuentry 'Dell fast: isolation (controller disabled)' --id isolation {
      linux /boot/Image earlycon=efifb console=tty0 keep_bootcon ignore_loglevel log_buf_len=8M panic=0 clk_ignore_unused pd_ignore_unused cpuidle.off=1 acpi=off arm-smmu.disable_bypass=0
      devicetree /boot/dtb/sc8180xp-dell-no-controller.dtb
      initrd /boot/initrd.gz
    }
    menuentry 'Dell fast: isolation (controller + SMMU disabled)' --id no-smmu {
      linux /boot/Image earlycon=efifb console=tty0 keep_bootcon ignore_loglevel log_buf_len=8M panic=0 clk_ignore_unused pd_ignore_unused cpuidle.off=1 acpi=off
      devicetree /boot/dtb/sc8180xp-dell-no-smmu.dtb
      initrd /boot/initrd.gz
    }
    menuentry 'Dell fast: isolation (controller + SMMU + clocks disabled)' --id no-clocks {
      linux /boot/Image earlycon=efifb console=tty0 keep_bootcon ignore_loglevel log_buf_len=8M panic=0 clk_ignore_unused pd_ignore_unused cpuidle.off=1 acpi=off
      devicetree /boot/dtb/sc8180xp-dell-no-clocks.dtb
      initrd /boot/initrd.gz
    }
    menuentry 'Dell fast: isolation (controller + SMMU + PHYs disabled)' --id no-phys {
      linux /boot/Image earlycon=efifb console=tty0 keep_bootcon ignore_loglevel log_buf_len=8M panic=0 clk_ignore_unused pd_ignore_unused cpuidle.off=1 acpi=off
      devicetree /boot/dtb/sc8180xp-dell-no-phys.dtb
      initrd /boot/initrd.gz
    }
    menuentry 'Dell fast: isolation (HS PHY0 only, no controller/SMMU)' --id hsphy0 {
      linux /boot/Image earlycon=efifb console=tty0 keep_bootcon ignore_loglevel log_buf_len=8M panic=0 clk_ignore_unused pd_ignore_unused cpuidle.off=1 acpi=off
      devicetree /boot/dtb/sc8180xp-dell-hsphy0.dtb
      initrd /boot/initrd.gz
    }
    menuentry 'Dell fast: USB2 host' {
      linux /boot/Image earlycon=efifb console=tty0 keep_bootcon ignore_loglevel log_buf_len=8M panic=0 clk_ignore_unused pd_ignore_unused cpuidle.off=1 acpi=off arm-smmu.disable_bypass=0 usbcore.autosuspend=-1 dell.usbtest=1
      devicetree /boot/dtb/sc8180xp-dell-usb.dtb
      initrd /boot/initrd.gz
    }
    menuentry 'Dell fast: known-working minimal DT' {
      linux /boot/Image earlycon=efifb console=tty0 keep_bootcon ignore_loglevel log_buf_len=8M panic=0 acpi=off
      devicetree /boot/dtb/sc8180xp-dell-inspiron-14-3420.dtb
      initrd /boot/initrd.gz
    }
  '';
  # Reuse the GRUB EFI binary from the full ISO, but give it a self-contained
  # FAT filesystem and a menu with short paths (no NixOS store closure).
  image = pkgs.runCommand "dell-fast-probe-usb.img" {
    nativeBuildInputs = with pkgs.buildPackages; [ dosfstools mtools grub2_efi ];
  } ''
    mkdir -p efi/EFI/BOOT efi/boot/dtb
    cp ${grubEfi}/EFI/BOOT/BOOTAA64.EFI efi/EFI/BOOT/
    cp ${grubConfig} efi/EFI/BOOT/grub.cfg
    grub-script-check efi/EFI/BOOT/grub.cfg
    touch efi/EFI/dell-boot-probe
    cp ${kernel}/Image efi/boot/Image
    cp ${baselineDtb}/qcom/sc8180xp-dell-inspiron-14-3420.dtb efi/boot/dtb/
    cp ${usbDtbs}/sc8180xp-dell-usb.dtb ${usbDtbs}/sc8180xp-dell-no-controller.dtb ${usbDtbs}/sc8180xp-dell-no-smmu.dtb ${usbDtbs}/sc8180xp-dell-no-clocks.dtb ${usbDtbs}/sc8180xp-dell-no-phys.dtb ${usbDtbs}/sc8180xp-dell-hsphy0.dtb efi/boot/dtb/
    cp ${initrd} efi/boot/initrd.gz
    # Raw removable-media FAT filesystem, no partition table. Some firmware
    # only boots partitioned disks: keep the original ISO as a fallback.
    bytes=$(du -sb efi | cut -f1)
    mib=$(( (bytes + 1048575) / 1048576 + 24 ))
    truncate -s "''${mib}M" $out
    mkfs.vfat -F 32 -S 512 -s 1 --invariant -i 44454C4C -n DELLFAST $out
    mcopy -s -i $out efi/* ::/
    fsck.vfat -vn $out
  '';
in image
