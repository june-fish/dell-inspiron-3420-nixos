# Installed NixOS for the Dell Inspiron 14 3420 (dual boot next to Windows).
#
# On the SSD since 2026-10-15 (see BOOT-RESULTS.md, "Installed on the SSD"):
#   nvme0n1p9  1 GiB FAT32, label DELLBOOT, GPT type ESP: this file's GRUB
#              (EFI/dell-linux), kernels, initrds, device trees
#   nvme0n1p10 btrfs, label dell-nixos: subvolumes @ (/), @home, @var, @nix
#              (compress=zstd, noatime)
# Firmware boot order is USB first, then this GRUB ("NixOS (SSD)"), then
# Windows: with the live stick plugged in, the stick boots; use
# `efibootmgr --bootnext <NixOS entry>` (or pull the stick) to get here.
#
# Userland is native aarch64 from cache.nixos.org; only the kernel is the
# cross-built one the live image uses (same derivation, built on the x86
# host). Booting is done by a small GRUB on its own FAT partition, because
# the device tree must be loaded by the boot loader and nothing else has
# been shown to keep the firmware display alive on this machine.
{ config, lib, pkgs, crossPkgs, customKernel, kernelSource, ... }:
let
  usbDtbs = import ./usb-test { pkgs = crossPkgs; inherit kernelSource; };
  # Native display (msm DPU, kms_no_iommu + CMA scanout), ADSP (battery,
  # charging) and Type-C (USB3, DisplayPort alt mode): the stick's default
  # `display` entry. The root is on the NVMe, so the ADSP is no concern.
  # Everything in one tree: audio (WCD9340: headphones, mics) + ADSP +
  # native display + Type-C (USB3, DP alt mode).
  # sc8180xp-dell-ssd: typec-audio plus the NVMe on the firmware-trained
  # x4 link through a generic ECAM host (2.1 GB/s instead of 1.5 at x2).
  dtbName = "sc8180xp-dell-ssd.dtb";
  # Stock UCM tree plus the Dell profile from ucm/ucm2.
  dellUcm = pkgs.runCommand "dell-alsa-ucm2" { } ''
    cp -r ${pkgs.alsa-ucm-conf}/share/alsa/ucm2 $out
    chmod -R u+w $out
    cp -r ${./ucm/ucm2}/. $out/
  '';
  grubEfi = pkgs.runCommand "dell-grub-efi" { nativeBuildInputs = [ pkgs.grub2_efi ]; } ''
    mkdir -p $out
    grub-mkimage \
      --directory=${pkgs.grub2_efi}/lib/grub/arm64-efi \
      --format=arm64-efi --prefix=/EFI/dell-linux \
      --output=$out/grubaa64.efi \
      --config=${pkgs.writeText "dell-grub-early.cfg" ''
        search --no-floppy --file --set=root /EFI/dell-linux/marker
        set prefix=($root)/EFI/dell-linux
        configfile $prefix/grub.cfg
      ''} \
      part_gpt part_msdos fat normal boot linux fdt chain \
      configfile search search_fs_file echo test sleep loadenv efi_gop
  '';
  # Called by switch-to-configuration with the new system's store path.
  # Keeps the kernel, initrd and device tree of the two newest generations
  # on the FAT partition. GRUB has no working keyboard here, so the menu
  # alternates like the live image did: if a boot never reaches the point
  # where dell-boot-ok clears the flag, the next power-on takes the older
  # generation.
  installHook = pkgs.writeShellScript "dell-install-bootloader" ''
    set -euo pipefail
    export PATH=${lib.makeBinPath (with pkgs; [ coreutils gnused gnugrep grub2_efi findutils ])}
    new=$1
    esp=/boot
    d=$esp/EFI/dell-linux
    mkdir -p "$d"
    touch "$d/marker"
    cp ${grubEfi}/grubaa64.efi "$d/grubaa64.efi.new" && mv "$d/grubaa64.efi.new" "$d/grubaa64.efi"

    gens=$(ls -d /nix/var/nix/profiles/system-*-link 2>/dev/null | sed 's/.*system-\([0-9]*\)-link/\1/' | sort -n | tail -n 2 | tac || true)
    entries=()
    add() { # name, toplevel
      local name=$1 top=$2 k i
      k=$(basename "$(dirname "$(readlink -f "$top/kernel")")")
      i=$(basename "$(dirname "$(readlink -f "$top/initrd")")")
      [ -e "$d/$k.Image" ] || cp "$top/kernel" "$d/$k.Image"
      [ -e "$d/$i.initrd" ] || cp "$top/initrd" "$d/$i.initrd"
      cp "$top/dell-dtb" "$d/$name.dtb"
      keep+=("$k.Image" "$i.initrd" "$name.dtb")
      entries+=("menuentry 'NixOS $name' --id $name {
      echo 'Dell NixOS: $name'
      linux /EFI/dell-linux/$k.Image init=$top/init $(cat "$top/kernel-params")
      devicetree /EFI/dell-linux/$name.dtb
      initrd /EFI/dell-linux/$i.initrd
    }")
    }
    keep=(marker grubaa64.efi grub.cfg grubenv deadman)
    add current "$new"
    for g in $gens; do
      t=$(readlink -f /nix/var/nix/profiles/system-$g-link)
      [ "$t" = "$(readlink -f "$new")" ] && continue
      add previous "$t"
      break
    done

    {
      echo 'set timeout=3'
      echo 'terminal_output console'
      echo 'set gfxpayload=keep'
      echo 'load_env'
      if [ "''${#entries[@]}" -gt 1 ]; then
        echo 'if [ "$pending" = "1" ]; then set default=previous; else set default=current; fi'
        echo 'set pending=1'
        echo 'save_env pending'
      else
        echo 'set default=current'
      fi
      printf '%s\n' "''${entries[@]}"
      echo "menuentry 'Windows' --id windows {"
      echo '  search --no-floppy --file --set=win /EFI/Microsoft/Boot/bootmgfw.efi'
      echo '  chainloader ($win)/EFI/Microsoft/Boot/bootmgfw.efi'
      echo '}'
    } > "$d/grub.cfg.new"
    grub-script-check "$d/grub.cfg.new"
    mv "$d/grub.cfg.new" "$d/grub.cfg"
    [ -e "$d/grubenv" ] || grub-editenv "$d/grubenv" create
    grub-editenv "$d/grubenv" set pending=0

    for f in "$d"/*; do
      b=$(basename "$f"); ok=
      for k in "''${keep[@]}"; do [ "$b" = "$k" ] && ok=1; done
      [ -n "$ok" ] || rm -f "$f"
    done
    sync
  '';
in {
  networking.hostName = "dell3420";
  system.stateVersion = "26.05";
  nixpkgs.hostPlatform = "aarch64-linux";
  nixpkgs.config.allowUnfree = true;

  boot.kernelPackages = customKernel;
  boot.kernelParams = [
    "console=tty0"
    "clk_ignore_unused"
    "pd_ignore_unused"
    # Core idle states are in the ssd tree (cluster states cannot be used:
    # see usb-test/default.nix); teo picks the deeper state more often than
    # menu did (menu left cpu0 in WFI ~10k times in 400 s when the core
    # state would have fit).
    "cpuidle.governor=teo"
    "acpi=off"
    # ASPM stays off at boot (L1 once dropped the NVMe link 40 ms after its
    # queues came up), but not compiled out of reach: per-link sysfs
    # switches (link/l1_aspm) let single links be tried at runtime.
    "pcie_aspm.policy=performance"
    # USB devices may autosuspend after 2 s; with dell-usb-runtime-pm the
    # controllers and PHYs of idle ports then power down too (-0.27 W measured
    # with one empty port; a suspended port wakes on hotplug).
    "usbcore.autosuspend=2"
    "msm.separate_gpu_kms=1"
    # 64 KiB-aligned GPU addresses: on the Adreno 680 a GMEM tile load reads
    # from the 64 KiB block the render target starts in; with page-aligned
    # buffers that is partly below the buffer and raised CCU translation
    # faults and GPU recoveries (BOOT-RESULTS.md, 2026-12-11). dellimg kernel
    # parameter; covers GL (kernel-allocated addresses), not Vulkan.
    "msm.gem_iova_align=65536"
    "modprobe.blacklist=msm,qcom_q6v5_pas"
    # Native display: msm scans out from CMA without the SMMU. 256M ran out
    # on a 4K monitor (USB-C to HDMI, 2026-12-10): each 3840x2160 scanout
    # buffer is 34 MB contiguous, allocations failed with 135 MB free
    # (fragmented), and mutter froze both outputs. CMA pages serve movable
    # allocations while unused, so a larger pool costs little.
    "cma=768M"
    "msm.kms_no_iommu=1"
    # eDP PSR: the LG LP140WFB panel advertises PSR1 (DPCD 0x70 = 0x01) and
    # "msm.psr_enabled=1" does enter self-refresh (display pipeline about
    # 0.7 W measured), but the panel then shows black with the backlight on,
    # also right after a fresh GDM start (2026-10-16, camera-verified; DRM
    # warns "driver disabled vblank in self-refresh"). Off until the DPU/panel
    # PSR sequence is understood.
    # A hang or panic must reset by itself (nobody may be at the machine).
    "qcom_wdt.early_enable=1"
    "watchdog.open_timeout=300"
    "panic=10"
    # panic records (and DPM watchdog backtraces) to EFI variables; RAM
    # (ramoops) is cleared by the firmware on every reset
    "pstore.backend=efi_pstore"
    "sysrq_always_enabled=1"
    "log_buf_len=8M"
    # KFENCE toggles its allocation gate on a timer (9 wakeups/s at idle);
    # a debugging aid this machine does not need.
    "kfence.sample_interval=0"
    # Leave the display GDSC on through system sleep. Turning it off in the
    # noirq phase while a DisplayPort alt-mode link is up (dock monitor) hung
    # every s2idle until the watchdog reset the machine; bisected with the
    # PM-core skip_noirq knob, 2026-10-23 (BOOT-RESULTS.md). With it, docked
    # suspend keeps the monitor and resumes with it.
    "core.sleep_keep_on=mdss_gdsc"
    # lets tools/dell-reboot.sh tell which system came up
    "dell.dt=ssd"
  ];
  boot.initrd.includeDefaultModules = false;
  boot.initrd.availableKernelModules = [
    "nvme" "phy_qcom_qmp_pcie" "btrfs" "ext4" "vfat" "nls_cp437" "nls_iso8859_1"
    "i2c_qcom_geni" "i2c_hid_of" "hid_multitouch" "usb_storage" "uas" "sd_mod"
  ];
  boot.initrd.kernelModules = [ "phy_qcom_qmp_pcie" "nvme" ];
  hardware.deviceTree.enable = lib.mkForce false;
  system.systemBuilderCommands = ''
    ln -s ${usbDtbs}/${dtbName} $out/dell-dtb
  '';

  boot.loader.grub.enable = false;
  boot.loader.external = {
    enable = true;
    installHook = installHook;
  };

  # (pcie_qcom is built into the kernel; the PHY and nvme are modules.)
  fileSystems = let
    sub = name: {
      device = "/dev/disk/by-label/dell-nixos";
      fsType = "btrfs";
      options = [ "subvol=${name}" "compress=zstd" "noatime" ];
    };
  in {
    "/" = sub "@";
    "/home" = sub "@home";
    "/var" = sub "@var" // { neededForBoot = true; };
    "/nix" = sub "@nix" // { neededForBoot = true; };
    "/boot" = { device = "/dev/disk/by-label/DELLBOOT"; fsType = "vfat"; options = [ "umask=0077" ]; };
  };
  services.btrfs.autoScrub = { enable = true; fileSystems = [ "/" ]; interval = "monthly"; };
  services.fstrim.enable = true;
  zramSwap.enable = true;
  # The APSS watchdog (in the device tree since the thermal tree): systemd
  # feeds it, a hung system or a hung shutdown resets. Hardware maximum 32 s.
  systemd.settings.Manager.RuntimeWatchdogSec = "20s";
  systemd.settings.Manager.RebootWatchdogSec = "30s";

  # Battery power log: on a dock nothing measures power, so whenever the
  # machine runs on battery record what it draws, with enough context
  # (backlight, load, tree, kernel) to compare power experiments later.
  systemd.services.dell-power-log = {
    description = "Log battery discharge power";
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.coreutils pkgs.gnugrep ];
    serviceConfig.Restart = "always";
    script = ''
      b=/sys/class/power_supply/qcom-battmgr-bat
      dt=$(grep -o 'dell.dt=[^ ]*' /proc/cmdline || true)
      while sleep 60; do
        [ "$(cat $b/status 2>/dev/null)" = Discharging ] || continue
        echo "$(date -Is) $dt kernel=$(uname -r) power_uW=$(cat $b/power_now) cap=$(cat $b/capacity)% bl=$(cat /sys/class/backlight/*/brightness 2>/dev/null | head -1) load=$(cut -d' ' -f1 /proc/loadavg)" >> /var/log/dell-power.log
      done
    '';
  };

  # Runtime PM for the USB controllers (dwc3 + its qcom glue + xHCI) and
  # their PHYs; the kernel leaves these at "on". Measured 2026-10-16 on
  # battery: 3.66 -> 3.37 W with only the empty dock port suspended. Plugging
  # the dock into a suspended port woke it and enumerated everything.
  systemd.services.dell-usb-runtime-pm = {
    description = "Allow runtime suspend of the USB controllers and PHYs";
    wantedBy = [ "multi-user.target" ];
    after = [ "multi-user.target" ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = ''
      for d in /sys/bus/platform/devices/*; do
        case "$(basename "$(readlink -f $d/driver 2>/dev/null)")" in
          dwc3|dwc3-qcom-legacy|dwc3-qcom|xhci-hcd|qcom-qmp-combo-phy|qcom-snps-hs-femto-v2-phy)
            echo auto > $d/power/control ;;
        esac
      done
    '';
  };

  # PCIe ASPM (L0s, L1, L1.1, L1.2) on both links once the system is up:
  # switching the policy to "default" enables every state both ends
  # support. Tested 2026-10-16 on the firmware-trained NVMe x4 link and the
  # Wi-Fi link: a 5-minute verified random-I/O soak plus Wi-Fi downloads, no
  # errors. Boot keeps "performance", so early boot is unchanged.
  systemd.services.dell-aspm = {
    description = "Enable PCIe ASPM on all links";
    wantedBy = [ "multi-user.target" ];
    after = [ "multi-user.target" ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = "echo default > /sys/module/pcie_aspm/parameters/policy";
  };

  # Night-time boots (22:00-09:00): keep the panel dark while GDM and the
  # session settle, so unattended test reboots light up the panel
  # as little as possible. Touching the brightness later still works.
  systemd.services.dell-quiet-hours = {
    description = "Keep the backlight off after night-time boots";
    wantedBy = [ "multi-user.target" ];
    after = [ "display-manager.service" ];
    serviceConfig.Type = "simple";
    script = ''
      h=$(date +%H)
      [ "$h" -ge 22 ] || [ "$h" -lt 9 ] || exit 0
      for i in $(seq 1 120); do
        # Mutter's lowest valid value, max(1, max_brightness / 100), not 0:
        # at 0 mutter treats the value as out of range and GNOME's dim and
        # undim on the greeter flickered the panel (2026-10-26). 2 of 255
        # looks black.
        for b in /sys/class/backlight/*; do
          m=$(cat $b/max_brightness); v=$((m / 100)); [ "$v" -ge 1 ] || v=1
          echo $v > $b/brightness
        done
        sleep 1
      done
    '';
  };

  # systemd 260's udevd decides whether its rules changed by comparing stat
  # records keyed by path, but the check keys them by the resolved path (the
  # store) and the loader by the path it opened (/etc/udev/rules.d/...). With
  # NixOS's symlinked rules.d the two never match, so udevd re-parsed every
  # rules file about once a second: 87 % of a core at an idle login screen
  # (BOOT-RESULTS.md, 2026-10-16). A real directory of copies makes the two
  # paths identical. setup-etc only warns about the directory afterwards.
  system.activationScripts.udev-rules-realdir = lib.stringAfter [ "etc" ] ''
    if [ -d /etc/static/udev/rules.d ]; then
      rm -rf /etc/udev/rules.d
      mkdir -p /etc/udev/rules.d
      cp -L /etc/static/udev/rules.d/* /etc/udev/rules.d/
    fi
  '';

  # A boot that gets this far is good: tell GRUB not to fall back next time.
  systemd.services.dell-boot-ok = {
    description = "Mark this boot as good for the GRUB fallback";
    wantedBy = [ "multi-user.target" ];
    after = [ "multi-user.target" ];
    path = [ pkgs.grub2_efi pkgs.iproute2 pkgs.coreutils ];
    serviceConfig.Type = "oneshot";
    script = ''
      sleep 60
      # A test boot (deadman marker present) only counts as good once it is
      # reachable: a tree that boots to the login screen without any network
      # device must not clear the fallback, or the next boot repeats it (the
      # OSI cluster-idle tree did that on 2026-10-16 and needed a hand).
      if [ -e /boot/EFI/dell-linux/deadman ]; then
        for i in $(seq 1 24); do
          ip route show default | grep -q . && break
          sleep 10
        done
        ip route show default | grep -q . || { echo "test boot without network: leaving the fallback armed"; exit 0; }
      fi
      grub-editenv /boot/EFI/dell-linux/grubenv set pending=0
    '';
  };

  hardware.firmware = [
    (pkgs.runCommand "dell-3420-firmware" { } ''
      src=${pkgs.linux-firmware}/lib/firmware
      mkdir -p $out/lib/firmware
      cd $src
      shopt -u nullglob
      for f in ath11k/QCA6390 qca/htbtfw20.tlv* qca/htnv20.bin* qca/crbtfw* qca/crnv* rtl_nic/rtl8156* rtl_nic/rtl8153* qcom/a630_sqe.fw* qcom/a640_gmu.bin*; do
        [ -e "$f" ] || { echo "missing firmware: $f" >&2; exit 1; }
        cp -rL --parents "$f" $out/lib/firmware/
        chmod -R u+w $out/lib/firmware
      done
      cp ${./firmware/ath11k-QCA6390-hw2.0-board.bin} $out/lib/firmware/ath11k/QCA6390/hw2.0/board.bin
    '')
  ];
  hardware.graphics.enable = true;

  # Same job as in the live image: the zap shader and the ADSP image exist
  # only in the Windows driver store. Fetched from the Windows partition
  # (read-only) at every boot; a copy is kept in /var/lib/dell-firmware (on
  # the SSD, never in the repo or the Nix store) and used when Windows cannot
  # be mounted (e.g. dirty after a resize, or a future Windows update moving
  # things). Runs before the display manager so GNOME finds the GPU.
  systemd.services.dell-gpu-firmware = {
    description = "Fetch the GPU and ADSP firmware (Windows partition, else the SSD copy) and load msm";
    wantedBy = [ "multi-user.target" ];
    before = [ "display-manager.service" ];
    path = with pkgs; [ coreutils util-linux findutils kmod diffutils ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = ''
      st=/proc/device-tree/soc/gpu@2c00000/status
      if [ ! -e "$st" ] || [ "$(tr -d '\0' < "$st")" != okay ]; then
        echo "GPU not enabled in this device tree"; exit 0
      fi
      d=/run/dell-fw/qcom/sc8180x/DELL/3420
      keep=/var/lib/dell-firmware
      mkdir -p /run/dell-win
      cp -rL /run/current-system/firmware/. /run/dell-fw/
      chmod -R u+w /run/dell-fw
      mkdir -p "$d"
      trap 'umount /run/dell-win 2>/dev/null || true' EXIT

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
        cdsp=$(find $repo -maxdepth 2 -ipath '*qcsubsys_ext_cdsp8180*' -name qccdsp8180.mbn | head -n 1)
        if [ -n "$zap" ]; then cp "$zap" "$d/"; fi
        if [ -n "$adsp" ]; then cp "$adsp" "$d/"; fi
        if [ -n "$cdsp" ]; then cp "$cdsp" "$d/"; fi
        umount /run/dell-win || true
      else
        echo "Windows partition not usable"
      fi
      install -d -m 700 "$keep"
      for f in qcdxkmsuc8180.mbn qcadsp8180.mbn qccdsp8180.mbn; do
        if [ -e "$d/$f" ]; then
          cmp -s "$d/$f" "$keep/$f" || install -m 600 "$d/$f" "$keep/$f"
        elif [ -f "$keep/$f" ]; then
          cp "$keep/$f" "$d/" && echo "$f from $keep"
        fi
      done
      if [ ! -e "$d/qcdxkmsuc8180.mbn" ]; then echo "qcdxkmsuc8180.mbn not found"; exit 0; fi
      echo -n /run/dell-fw > /sys/module/firmware_class/parameters/path
      modprobe msm
      # Only does anything when the device tree enables remoteproc@17300000.
      if [ -e "$d/qcadsp8180.mbn" ]; then modprobe qcom_q6v5_pas || true; fi
    '';
  };

  # Tailscale with Tailscale SSH (see TAILSCALE.md). State persists on the
  # SSD; the auth key (reusable, ephemeral, tagged) lives in
  # /var/lib/dell-tailscale/authkey, root-only, written once at install time
  # from secrets/tailscale.yaml. If the ephemeral node is ever removed
  # (offline too long), autoconnect logs in again with the same key.
  services.tailscale = {
    enable = true;
    authKeyFile = "/var/lib/dell-tailscale/authkey";
    extraUpFlags = [ "--ssh" "--hostname=dell3420" ];
  };
  networking.firewall.trustedInterfaces = [ "tailscale0" ];
  # Docked, the dock Ethernet and Wi-Fi share a subnet; strict reverse-path
  # filtering then drops every reply that arrives on Wi-Fi.
  networking.firewall.checkReversePath = "loose";
  systemd.services.tailscaled-autoconnect = {
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = { Restart = "on-failure"; RestartSec = 15; TimeoutStartSec = 120; };
    unitConfig.StartLimitIntervalSec = 0;
  };
  # The auth key makes this an ephemeral node, which the control plane
  # deletes after a while offline (a night asleep). tailscaled does not
  # notice and keeps reporting Running while unreachable. If this node has
  # been offline for two checks in a row while the network works, register
  # again with the stored key.
  systemd.services.dell-tailscale-watchdog = {
    description = "Re-register with Tailscale if the node was deleted";
    after = [ "tailscaled.service" "network-online.target" ];
    path = [ config.services.tailscale.package pkgs.jq pkgs.iputils pkgs.coreutils ];
    serviceConfig.Type = "oneshot";
    script = ''
      f=/run/dell-tailscale-offline
      online=$(tailscale status --json 2>/dev/null | jq -r '.Self.Online // false')
      if [ "$online" = true ] || ! ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1; then
        rm -f $f; exit 0
      fi
      if [ -e $f ]; then
        echo "node offline in the control plane twice in a row; registering again"
        tailscale logout || true
        tailscale up --auth-key=file:/var/lib/dell-tailscale/authkey --ssh --hostname=dell3420
        rm -f $f
      else
        touch $f
      fi
    '';
  };
  systemd.timers.dell-tailscale-watchdog = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnBootSec = "5min"; OnUnitActiveSec = "5min"; };
  };
  # Tailscale SSH must serve the same host keys the system's sshd has.
  systemd.services.tailscaled = {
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

  # Armed only while /boot/EFI/dell-linux/deadman exists (for unattended test
  # boots): no default route after six minutes means nobody can reach the
  # machine, so reset; with the stick plugged in, the firmware then boots it.
  # Not armed in normal use, where an offline laptop is fine.
  systemd.services.dell-deadman = {
    description = "Reset an unreachable test boot";
    wantedBy = [ "multi-user.target" ];
    unitConfig.ConditionPathExists = "/boot/EFI/dell-linux/deadman";
    path = [ pkgs.iproute2 pkgs.iputils pkgs.coreutils pkgs.gawk ];
    serviceConfig.Type = "simple";
    script = ''
      ok() {
        gw=$(ip route show default | awk '{print $3; exit}')
        [ -n "$gw" ] && ping -c 2 -W 2 "$gw" >/dev/null 2>&1
      }
      sleep 360
      ok && exit 0
      sleep 60
      ok && exit 0
      echo "no network; resetting"
      sync
      echo b > /proc/sysrq-trigger
    '';
  };

  services.xserver.enable = true;
  services.displayManager.gdm.enable = true;
  programs.firefox.enable = true;
  time.timeZone = "America/Chicago";
  services.desktopManager.gnome.enable = true;
  networking.networkmanager.enable = true;
  services.openssh.enable = true;
  # Suspend (s2idle) works through systemd undocked and docked, with the
  # dock monitor kept (core.sleep_keep_on=mdss_gdsc above), RTC, power key
  # and lid wakes. It is OFF for now (2026-12-11): the laptop slept
  # with the lid closed and dropped off the tailnet during unattended
  # remote work. The lid is ignored everywhere and suspend is refused
  # (AllowSuspend = no also stops GNOME's menu and idle suspend). GNOME's
  # idle suspend stays off as well (dconf below). To bring suspend back:
  # HandleLidSwitch/HandleLidSwitchExternalPower = "suspend", AllowSuspend
  # = "yes".
  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandleLidSwitchExternalPower = "ignore";
    HandleLidSwitchDocked = "ignore";
  };
  systemd.sleep.settings.Sleep = {
    AllowSuspend = "no";
    SuspendState = "freeze";
    AllowHibernation = "no";
    AllowHybridSleep = "no";
    AllowSuspendThenHibernate = "no";
  };
  # GTK 4 draws with Vulkan by default, i.e. Mesa's turnip on the Adreno 680,
  # which faults (CCU read translation faults) and garbles GNOME Web,
  # Settings and other GTK 4 apps. Its GL renderer on freedreno is clean.
  environment.sessionVariables.GSK_RENDERER = "ngl";
  # Freedreno's UBWC (compressed buffers) still faults: gnome-shell, GNOME
  # Console and Firefox took ~110 CCU read translation faults a minute and a
  # GPU reset about every 5 minutes, each stalling the desktop (2026-12-10).
  # noubwc stops the faults (BOOT-RESULTS.md, 2026-10-12) at some bandwidth.
  #
  # 2026-12-11: UBWC was not the cause. The CCU faults are GMEM tile loads:
  # the Adreno 680 touches the start of the 64 KiB block that holds the
  # render target's first bytes, and faults when nothing is mapped there
  # (the kernel handed out page-aligned addresses). Fixed in the kernel with
  # msm.gem_iova_align=65536 (boot.kernelParams above): 0 faults in 11 runs
  # of tools/gpu-ab.sh against 1-13 per run without it. FD_MESA_DEBUG=sysmem
  # also avoids them (no tile loads) and is the fallback if the parameter
  # ever has to go. noubwc is kept only because nobody has looked at UBWC
  # output by eye since; it made no difference to the fault counts.
  environment.sessionVariables.FD_MESA_DEBUG = "noubwc";
  # The gsettings overrides below never reached the session (gsd-power still
  # saw 'suspend' after 900 s and warned about suspending), so set the same
  # through the system dconf database, which GNOME always reads, for the user
  # session and for GDM's greeter (which has its own idle timer).
  programs.dconf.profiles = let
    noIdleSuspend = {
      settings = {
        "org/gnome/settings-daemon/plugins/power" = {
          sleep-inactive-ac-type = "nothing";
          sleep-inactive-battery-type = "nothing";
          power-button-action = "interactive";
        };
      };
    };
  in {
    user.databases = [ noIdleSuspend {
      # GNOME hides "Log Out" when there is only one user account.
      settings."org/gnome/shell".always-show-log-out = true;
    } ];
    gdm.databases = [ noIdleSuspend ];
  };
  services.desktopManager.gnome.extraGSettingsOverrides = ''
    [org.gnome.settings-daemon.plugins.power]
    sleep-inactive-ac-type='nothing'
    sleep-inactive-battery-type='nothing'
    [org.gnome.desktop.session]
    idle-delay=uint32 0
  '';

  users.users.june = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" "video" ];
    initialPassword = "changeme";
    openssh.authorizedKeys.keyFiles = [ ./ssh-authorized-keys ];
  };
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./ssh-authorized-keys ];
  security.sudo.wheelNeedsPassword = false;
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  # ALSA UCM profile for headphones and the internal DMICs (ucm/). alsa-lib
  # links the stock tree at build time, so point it at a merged copy instead
  # of overriding alsa-ucm-conf (which would rebuild everything above it).
  environment.variables.ALSA_CONFIG_UCM2 = "${dellUcm}";
  # TODO: that option is obsolete
  # systemd.user.extraConfig = "DefaultEnvironment=ALSA_CONFIG_UCM2=${dellUcm}";
  environment.systemPackages = with pkgs; [ alsa-utils efibootmgr usbutils pciutils dtc git vim mesa-demos glmark2 ntfs3g btrfs-progs compsize neovim claude-code ];
}
