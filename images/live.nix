# Full NixOS live system for the Dell Inspiron 14 3420, booted entirely from
# RAM. The boot stick sits on a USB-C controller that this device tree does not
# describe, so Linux cannot read it: GRUB (using firmware USB) loads the kernel
# and one large initrd that already contains the squashfs store, exactly like
# a netboot. Only the USB-A port (keyboard, hub, network dongle) is live.
{
  config,
  lib,
  pkgs,
  modulesPath,
  kernelSource,
  ...
}:
let
  cfg = config.dellLive;
  usbDtbs = import ../usb-test { inherit pkgs kernelSource; };
  # The one configuration that enumerated a keyboard with the panel alive
  # (USB-A since dellboot25, Type-C since the first live boots).
  dtbName = "sc8180xp-dell-thermal.dtb";
  grubEfi = config.system.build.dellLiveEfi;
  kernel = config.boot.kernelPackages.kernel;
  kernelId = builtins.substring 0 8 (baseNameOf kernel);
  params = lib.concatStringsSep " " config.boot.kernelParams;
  init = "init=${config.system.build.toplevel}/init";
  # No keyboard works in GRUB, so the menu cannot be driven by hand. Alternate
  # on every power-on between the device tree under test and the last one known
  # to work, so a bad experiment costs one power cycle, not a reflash.
  # Overnight, unattended: keep the panel as dark as a lit backlight allows.
  # Kernel and systemd stay quiet on the console and dell-dark blanks it. The
  # log is still mirrored to the stick by dell-rawlog. Set to "" to get the
  # boot text back for filming.
  darkParams = "";
  testDtb = "sc8180xp-dell-adsp.dtb";
  # Default boot (alternating with known-good): native display + ADSP +
  # Type-C (USB3 on both ports, DisplayPort alt mode through the dock).
  # Native display: dispcc_sm8250 loads by itself and dell-gpu-firmware loads
  # msm (GPU + KMS, separate cards) with kms_no_iommu, so msm takes the panel
  # over from the firmware's framebuffer. Needs the VBIF memtype fix in the
  # kernel; without it the panel goes black (SSH is unaffected).
  displayDtb = "sc8180xp-dell-typec.dtb";
  liveEntry = liveEntryBl "";
  # blacklist: extra modules (",name,...") to keep from loading by themselves.
  liveEntryBl = blacklist: id: title: dtb: extra: ''
    menuentry '${title}' --id ${id} {
      echo 'Dell live NixOS: ${id}, device tree ${dtb}, kernel ${kernelId}'
      echo 'Loading kernel and a large initrd; this can take a minute or two...'
      linux /boot/Image ${init} ${params} pcie_aspm=off msm.separate_gpu_kms=1 modprobe.blacklist=msm,qcom_q6v5_pas${blacklist} dell.dt=${id}${extra}${darkParams}
      # Never boot the kernel without its device tree: with acpi=off that is a
      # silent hang that nothing can recover (it happened when a test tree
      # was missing from the stick). Fall through to a reboot instead; the
      # alternating default then picks the other entry.
      if ! devicetree /boot/dtb/${dtb}; then
        echo 'device tree /boot/dtb/${dtb} missing, rebooting'
        sleep 3
        reboot
      fi
      initrd /boot/initrd
    }
  '';
  grubConfig = pkgs.writeText "dell-live-grub.cfg" (
    builtins.unsafeDiscardStringContext ''
      set timeout=3
      terminal_output console
      set gfxpayload=keep

      load_env
      if [ "$rotate" = "1" ]; then
        set default=known-good
        set rotate=0
      else
        set default=display
        set rotate=1
      fi
      save_env rotate
      # One boot of another entry (tools/boot-ssd-once.sh sets oneshot=ssd);
      # the rotation above still advances, so a failed one-shot boot is
      # followed by the usual alternation.
      if [ -n "$oneshot" ]; then
        set default="$oneshot"
        set oneshot=
        save_env oneshot
      fi

      ${liveEntry "test" "Dell live NixOS, device tree under test" testDtb
        " qcom_wdt.early_enable=1 watchdog.open_timeout=300 panic=10"
      }
      ${liveEntry "known-good"
        "Dell live NixOS, known-good device tree (USB, NVMe, Wi-Fi, keyboard, touchpad, GPU)"
        dtbName
        ""
      }
      ${liveEntry "test-verbose" "Dell live NixOS, test device tree, verbose" testDtb
        " keep_bootcon ignore_loglevel"
      }
      ${liveEntry "display" "Dell live NixOS, native display" displayDtb
        " cma=256M msm.kms_no_iommu=1 qcom_wdt.early_enable=1 watchdog.open_timeout=300 panic=10"
      }

      # The installed system on the NVMe (dell-system.nix): hand over to its
      # own GRUB menu on DELLBOOT. The firmware ignores BootNext on this
      # machine, so this is the way to reach it with the stick plugged in.
      menuentry 'NixOS on the internal SSD (hands over to its own GRUB menu)' --id ssd {
        if search --no-floppy --file --set=root /EFI/dell-linux/marker; then
          set prefix=($root)/EFI/dell-linux
          configfile /EFI/dell-linux/grub.cfg
        fi
        echo 'SSD boot partition not found, rebooting'
        sleep 3
        reboot
      }
    ''
  );
in
{
  imports = [ "${modulesPath}/installer/netboot/netboot-minimal.nix" ];

  # Files that are not in this repository. Set them from your own (private)
  # configuration: nixosConfigurations.live.extendModules.
  options.dellLive = {
    authorizedKeyFiles = lib.mkOption {
      type = lib.types.listOf lib.types.path;
      default = [ ];
      description = "SSH public key files for root and nixos on the live image.";
    };
    wifiBoardFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        The QCA6390 board file (bdwlan.elf from the Windows driver store; see
        hardware.dell-inspiron-14-3420.firmware.wifiBoardFile). Without it
        the live image has no Wi-Fi.
      '';
    };
    tailscaleSecretFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        A sops file with a `tailscale_authkey` entry, encrypted for an age
        key that is kept on the boot stick as /dell-secrets/age.key. null:
        Tailscale does not log in.
      '';
    };
  };

  config = {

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
    boot.supportedFilesystems = lib.mkForce [
      "btrfs"
      "ext4"
      "f2fs"
      "ntfs"
      "vfat"
      "xfs"
    ];
    hardware.deviceTree.enable = lib.mkForce false;
    # linux-firmware would roughly double the initrd GRUB has to read over
    # firmware USB. USB Ethernet and phone tethering need none of it.
    hardware.enableRedistributableFirmware = lib.mkForce false;
    hardware.enableAllHardware = lib.mkForce false;
    # Only what this machine has been seen to ask for: the QCA6390 WLAN/BT
    # card on PCIe port 0, the Realtek USB Ethernet adapter's patch file, and
    # the Adreno 680's microcode (it uses a630_sqe.fw and a640_gmu.bin).
    hardware.firmware = [
      (pkgs.runCommand "dell-3420-firmware" { } ''
        src=${pkgs.linux-firmware}/lib/firmware
        # stdenv sets nullglob, which would silently skip a pattern that matches
        # nothing (as happened with the non-existent a680_* names).
        shopt -u nullglob
        mkdir -p $out/lib/firmware
        cd $src
        for f in ath11k/QCA6390 qca/htbtfw20.tlv* qca/htnv20.bin* qca/crbtfw* qca/crnv* rtl_nic/rtl8156* rtl_nic/rtl8153* qcom/a630_sqe.fw* qcom/a640_gmu.bin*; do
          [ -e "$f" ] || { echo "missing firmware: $f" >&2; exit 1; }
          cp -rL --parents "$f" $out/lib/firmware/
          chmod -R u+w $out/lib/firmware
        done
        # board-2.bin has no entry for this card (board id 0x17); see firmware/README.md.
        ${lib.optionalString (
          cfg.wifiBoardFile != null
        ) "cp ${cfg.wifiBoardFile} $out/lib/firmware/ath11k/QCA6390/hw2.0/board.bin"}
        find $out -type f | sort
      '')
    ];
    boot.initrd.availableKernelModules = lib.mkForce [
      "squashfs"
      "overlay"
    ];
    documentation.enable = lib.mkForce false;

    # Remote access once any USB network device comes up (DHCP is on by default).
    services.openssh.enable = true;
    users.users.root.openssh.authorizedKeys.keyFiles = cfg.authorizedKeyFiles;
    users.users.nixos.openssh.authorizedKeys.keyFiles = cfg.authorizedKeyFiles;
    environment.systemPackages = with pkgs; [
      usbutils
      pciutils
      dtc
      ethtool
      iw
      evtest
      libgpiod
      i2c-tools
    ];

    # Tailscale with Tailscale SSH, so the machine is reachable from any
    # network. The auth key is in a sops-encrypted file
    # (dellLive.tailscaleSecretFile); the age key that decrypts it is only on the boot
    # stick (/dell-secrets/age.key), never in the repo or the Nix store. Root
    # is a tmpfs, so every boot joins again: use a reusable, ephemeral,
    # pre-approved, tagged key. Without a secret file there is no Tailscale.
    services.tailscale = lib.mkIf (cfg.tailscaleSecretFile != null) {
      enable = true;
      authKeyFile = "/run/dell-tailscale/authkey";
      extraUpFlags = [
        "--ssh"
        "--hostname=dell3420"
      ];
    };
    networking.firewall.trustedInterfaces = [ "tailscale0" ];
    # Docked, dock Ethernet and Wi-Fi share a subnet; strict rp filtering
    # drops every reply arriving on Wi-Fi.
    networking.firewall.checkReversePath = "loose";
    # nixpkgs' autoconnect only sends the auth key when the backend state
    # changes; if that first `tailscale up` fails (network not up yet, e.g. a
    # slow DHCP on a new network) it waits in NeedsLogin until the start
    # timeout and never retries, leaving only an interactive login. Wait for
    # the network and keep retrying instead.
    systemd.services.tailscaled-autoconnect = lib.mkIf (cfg.tailscaleSecretFile != null) {
      after = [
        "network-online.target"
        "dell-tailscale-key.service"
      ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Restart = "on-failure";
        RestartSec = 15;
        TimeoutStartSec = 120;
      };
      unitConfig.StartLimitIntervalSec = 0;
    };
    # Tailscale SSH serves its own host keys (/var/lib/tailscale/ssh) but the
    # tailnet advertises the system ones (/etc/ssh), so `tailscale ssh` rejects
    # the server as "host key changed". Root is a tmpfs, so both are new every
    # boot: hand tailscaled the system keys before it starts.
    systemd.services.tailscaled = lib.mkIf (cfg.tailscaleSecretFile != null) {
      after = [ "sshd-keygen.service" ];
      wants = [ "sshd-keygen.service" ];
      preStart = lib.mkBefore ''
        install -d -m 700 /var/lib/tailscale/ssh
        for t in ed25519 ecdsa rsa; do
          if [ -f /etc/ssh/ssh_host_''${t}_key ]; then
            install -m 600 /etc/ssh/ssh_host_''${t}_key /var/lib/tailscale/ssh/ssh_host_''${t}_key
          fi
        done
      '';
    };
    systemd.services.dell-tailscale-key = lib.mkIf (cfg.tailscaleSecretFile != null) {
      description = "Decrypt the Tailscale auth key with the age key on the boot stick";
      wantedBy = [ "multi-user.target" ];
      # The stick drops off USB once the ADSP starts (dell-gpu-firmware).
      before = [
        "tailscaled-autoconnect.service"
        "dell-gpu-firmware.service"
      ];
      path = [
        pkgs.util-linux
        pkgs.coreutils
        pkgs.sops
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        dev=/dev/disk/by-label/DELLLIVE
        for i in $(seq 1 30); do [ -b "$dev" ] && break; sleep 1; done
        if [ ! -b "$dev" ]; then echo "boot stick not found"; exit 0; fi
        m=$(mktemp -d)
        mount -o ro -t vfat "$dev" "$m" || { echo "cannot mount the boot stick"; exit 0; }
        if [ -f "$m/dell-secrets/age.key" ]; then
          install -d -m 700 /run/dell-tailscale
          if SOPS_AGE_KEY_FILE="$m/dell-secrets/age.key" sops -d --extract '["tailscale_authkey"]' \
               ${cfg.tailscaleSecretFile} > /run/dell-tailscale/authkey.new; then
            chmod 600 /run/dell-tailscale/authkey.new
            mv /run/dell-tailscale/authkey.new /run/dell-tailscale/authkey
            echo "Tailscale auth key ready"
          else
            rm -f /run/dell-tailscale/authkey.new
            echo "could not decrypt the Tailscale auth key"
          fi
        else
          echo "no /dell-secrets/age.key on the boot stick"
        fi
        umount "$m"; rmdir "$m"
      '';
    };

    # A test device tree reset the machine about half a minute into boot and,
    # running from RAM, left no trace. Mirror the kernel log to the boot stick
    # every two seconds. It is written raw, 2 GiB into the device and far past
    # the 616 MiB FAT filesystem, so a reset mid-write cannot damage the files
    # the machine boots from. One 64 MiB slot per menu entry, so the known-good
    # boot that follows a failed test boot does not overwrite its log.
    # Read back with: dd if=/dev/sda bs=1M skip=2048 count=2 | strings | less
    systemd.services.dell-rawlog = {
      description = "Mirror the kernel log to a raw area of the boot stick";
      wantedBy = [ "sysinit.target" ];
      unitConfig.DefaultDependencies = false;
      path = with pkgs; [
        coreutils
        util-linux
        systemd
      ];
      serviceConfig.Restart = "always";
      script = ''
        dt=unknown
        for word in $(cat /proc/cmdline); do
          case "$word" in dell.dt=*) dt="''${word#dell.dt=}" ;; esac
        done
        case "$dt" in known-good) slot=1 ;; *) slot=0 ;; esac
        link=/dev/disk/by-label/DELLLIVE
        while :; do
          if [ -b "$link" ]; then
            dev=$(readlink -f "$link")
            # Only ever the USB boot stick, and only if it is big enough that
            # the log area lies beyond the filesystem.
            if [ "$(lsblk -dno TRAN "$dev")" = usb ] && [ "$(blockdev --getsize64 "$dev")" -gt 4294967296 ]; then
              {
                echo "=== DELLLOG dt=$dt uptime=$(cat /proc/uptime) ==="
                dmesg
                echo "=== JOURNAL TAIL ==="
                journalctl -b -n 200 --no-pager -o short-monotonic 2>/dev/null
                echo "=== DELLLOG END ==="
                head -c 65536 /dev/zero
              } | head -c 16777216 > /run/dell-rawlog.txt
              dd if=/run/dell-rawlog.txt of="$dev" bs=1M seek=$((2048 + slot * 64)) conv=notrunc,fsync status=none || true
            fi
          fi
          sleep 2
        done
      '';
    };

    # The GPU needs its zap shader, which is signed per OEM and exists only in
    # this laptop's Windows driver store. It is not copied into the repository:
    # fetch it at boot from the Windows partition (mounted read-only) into a
    # RAM-only firmware directory, then load the msm driver, which is kept from
    # auto-loading by modprobe.blacklist=msm,qcom_q6v5_pas so that it cannot ask for the file
    # too early. Does nothing unless the device tree enables the GPU.
    # With a watchdog device present (test trees), systemd keeps it fed and a
    # hung system resets after a minute. No effect without one.
    systemd.settings.Manager.RuntimeWatchdogSec = "20s"; # the hardware maximum is 32 s
    # A hung shutdown must reset too (the default of 10 min is beyond what the
    # hardware can do, and then nothing guards the shutdown).
    systemd.settings.Manager.RebootWatchdogSec = "30s";

    # Test entries only: if the machine cannot reach its gateway three minutes
    # after boot (and still cannot a minute later), nobody can reach it either,
    # so force a reboot; the stick's alternating menu then boots the known-good
    # entry. Covers the "alive but unreachable" case the watchdog does not.
    systemd.services.dell-test-deadman = {
      description = "Reboot a test boot that never reaches the network";
      wantedBy = [ "multi-user.target" ];
      unitConfig.ConditionKernelCommandLine = "dell.dt=test";
      path = [
        pkgs.iproute2
        pkgs.iputils
        pkgs.coreutils
        pkgs.gawk
      ];
      serviceConfig.Type = "simple";
      script = ''
        ok() {
          gw=$(ip route show default | awk '{print $3; exit}')
          [ -n "$gw" ] && ping -c 2 -W 2 "$gw" >/dev/null 2>&1
        }
        sleep 180
        ok && exit 0
        sleep 60
        ok && exit 0
        echo "test boot has no network; forcing a reboot"
        sync
        echo b > /proc/sysrq-trigger
      '';
    };

    systemd.services.dell-gpu-firmware = {
      description = "Fetch the GPU and ADSP firmware (Windows partition, else the stick) and load msm";
      wantedBy = [ "multi-user.target" ];
      path = with pkgs; [
        coreutils
        util-linux
        findutils
        kmod
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        st=/proc/device-tree/soc/gpu@2c00000/status
        if [ ! -e "$st" ] || [ "$(tr -d '\0' < "$st")" != okay ]; then
          echo "GPU not enabled in this device tree"; exit 0
        fi
        d=/run/dell-fw/qcom/sc8180x/DELL/3420
        mkdir -p /run/dell-win /run/dell-stick
        # Real copies: the top-level entries are symlinks into the store.
        cp -rL /run/current-system/firmware/. /run/dell-fw/
        chmod -R u+w /run/dell-fw
        mkdir -p "$d"
        trap 'umount /run/dell-win /run/dell-stick 2>/dev/null || true' EXIT

        # 1. The Windows driver store (the zap shader, and the ADSP image: the
        #    ADSP, i.e. battery, charging and USB-C, is started by Linux here).
        dev=
        for i in $(seq 1 30); do
          dev=$(lsblk -rno PATH,FSTYPE,LABEL | while read -r p t l; do
            if [ "$t" = ntfs ] && [ "$l" = OS ]; then echo "$p"; break; fi; done) || true
          if [ -n "$dev" ]; then break; fi
          sleep 1
        done
        if [ -n "$dev" ] && mount -t ntfs3 -o ro "$dev" /run/dell-win; then
          repo=/run/dell-win/Windows/System32/DriverStore/FileRepository
          zap=$(find $repo -maxdepth 2 -ipath '*qcdx8180*' -name qcdxkmsuc8180.mbn | head -n 1)
          adsp=$(find $repo -maxdepth 2 -ipath '*qcsubsys_ext_adsp8180*' -name qcadsp8180.mbn | head -n 1)
          if [ -n "$zap" ]; then cp "$zap" "$d/"; fi
          if [ -n "$adsp" ]; then cp "$adsp" "$d/"; fi
          umount /run/dell-win || true
        else
          echo "Windows partition not usable"
        fi

        # 2. Fallback: copies on the boot stick (/dell-firmware, written by
        #    tools/stick-install-firmware.sh; not in the repo). Must be read
        #    before the ADSP starts: the stick drops off USB after that.
        if [ ! -e "$d/qcdxkmsuc8180.mbn" ] || [ ! -e "$d/qcadsp8180.mbn" ]; then
          if [ -b /dev/disk/by-label/DELLLIVE ] && mount -o ro -t vfat /dev/disk/by-label/DELLLIVE /run/dell-stick; then
            for f in qcdxkmsuc8180.mbn qcadsp8180.mbn; do
              if [ ! -e "$d/$f" ] && [ -f "/run/dell-stick/dell-firmware/$f" ]; then
                cp "/run/dell-stick/dell-firmware/$f" "$d/" && echo "$f from the boot stick"
              fi
            done
            umount /run/dell-stick || true
          fi
        fi
        if [ ! -e "$d/qcdxkmsuc8180.mbn" ]; then echo "qcdxkmsuc8180.mbn not found"; exit 0; fi
        echo -n /run/dell-fw > /sys/module/firmware_class/parameters/path
        sync
        sleep 3
        modprobe msm
        # Only does anything when the device tree enables remoteproc@17300000.
        if [ -e "$d/qcadsp8180.mbn" ]; then modprobe qcom_q6v5_pas || true; fi
      '';
    };

    systemd.services.dell-dark = {
      description = "Blank the firmware framebuffer console (dell.dark=1)";
      wantedBy = [ "multi-user.target" ];
      after = [ "getty@tty1.service" ];
      path = with pkgs; [
        coreutils
        util-linux
      ];
      serviceConfig.Type = "oneshot";
      script = ''
        case " $(cat /proc/cmdline) " in *" dell.dark=1 "*) ;; *) exit 0 ;; esac
        dmesg -n 1
        echo 0 > /sys/class/graphics/fbcon/cursor_blink || true
        sleep 3
        printf '\033[2J\033[H\033[?25l' > /dev/tty1 || true
        TERM=linux setterm --blank force > /dev/tty1 || true
        cat /dev/zero > /dev/fb0 2>/dev/null || true
      '';
    };

    # The internal keyboard is an EC HID device that may report power, sleep or
    # lid events. Do not let a stray one switch off a machine nobody is at.
    services.logind.settings.Login = {
      HandlePowerKey = "ignore";
      HandlePowerKeyLongPress = "ignore";
      HandleSuspendKey = "ignore";
      HandleHibernateKey = "ignore";
      HandleLidSwitch = "ignore";
      HandleLidSwitchExternalPower = "ignore";
      HandleLidSwitchDocked = "ignore";
    };
    services.getty.helpLine = lib.mkAfter ''

      Dell 3420 live system. Only the USB-A port works. Plug a USB Ethernet
      adapter or a tethering phone in through a hub, then run `ip -br a`.
      sshd is running; root and nixos accept the baked-in SSH keys.
    '';

    system.build.dellLiveEfi =
      pkgs.runCommand "dell-live-efi"
        {
          nativeBuildInputs = [ pkgs.buildPackages.grub2_efi ];
        }
        ''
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
    system.build.dellLiveImage =
      pkgs.runCommand "dell-live-nixos.img"
        {
          nativeBuildInputs = with pkgs.buildPackages; [
            dosfstools
            mtools
            grub2_efi
          ];
        }
        ''
          mkdir -p efi/EFI/BOOT efi/boot/dtb
          cp ${grubEfi}/EFI/BOOT/BOOTAA64.EFI efi/EFI/BOOT/
          cp ${grubConfig} efi/EFI/BOOT/grub.cfg
          grub-script-check efi/EFI/BOOT/grub.cfg
          touch efi/EFI/dell-live
          cp ${kernel}/Image efi/boot/Image
          # Every built tree goes on the stick (a few MB): the test entry gets
          # re-pointed at different trees by hand, and a tree that is not there
          # means a kernel booted without one.
          cp ${usbDtbs}/*.dtb efi/boot/dtb/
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
  };
}
