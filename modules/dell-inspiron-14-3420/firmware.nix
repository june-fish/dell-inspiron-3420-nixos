# Firmware: the linux-firmware files this machine uses, the Wi-Fi board file,
# and (optionally) the GPU/ADSP/CDSP images from the Windows partition.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.hardware.dell-inspiron-14-3420;
in
lib.mkMerge [
  {
    hardware.firmware = [
      (pkgs.runCommand "dell-3420-firmware" { } (
        ''
          src=${pkgs.linux-firmware}/lib/firmware
          mkdir -p $out/lib/firmware
          cd $src
          shopt -u nullglob
          for f in ath11k/QCA6390 qca/htbtfw20.tlv* qca/htnv20.bin* qca/crbtfw* qca/crnv* rtl_nic/rtl8156* rtl_nic/rtl8153* qcom/a630_sqe.fw* qcom/a640_gmu.bin*; do
            [ -e "$f" ] || { echo "missing firmware: $f" >&2; exit 1; }
            cp -rL --parents "$f" $out/lib/firmware/
            chmod -R u+w $out/lib/firmware
          done
        ''
        + lib.optionalString (cfg.firmware.wifiBoardFile != null) ''
          cp ${cfg.firmware.wifiBoardFile} $out/lib/firmware/ath11k/QCA6390/hw2.0/board.bin
        ''
      ))
    ];
  }

  # No board file in the configuration: take bdwlan.elf from the Windows
  # driver store (once; saved in /var/lib/dell-firmware), serve it from
  # /run/dell-fw (the firmware path dell-gpu-firmware also uses) and reprobe
  # ath11k, which found no board file when it loaded.
  (lib.mkIf (cfg.firmware.wifiBoardFile == null) {
    systemd.services.dell-wifi-board = {
      description = "Fetch the Wi-Fi board file from the Windows partition";
      wantedBy = [ "multi-user.target" ];
      before = [
        "NetworkManager.service"
        "dell-gpu-firmware.service"
      ];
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
        keep=/var/lib/dell-firmware
        install -d -m 700 "$keep"
        if [ ! -s "$keep/board.bin" ]; then
          dev=
          for i in $(seq 1 30); do
            dev=$(lsblk -rno PATH,FSTYPE,LABEL | while read -r p t l; do
              if [ "$t" = ntfs ] && [ "$l" = OS ]; then echo "$p"; break; fi; done) || true
            if [ -n "$dev" ]; then break; fi
            sleep 1
          done
          mkdir -p /run/dell-win
          if [ -n "$dev" ] && mount -t ntfs3 -o ro "$dev" /run/dell-win; then
            repo=/run/dell-win/Windows/System32/DriverStore/FileRepository
            f=$(find $repo -maxdepth 2 -ipath '*qcwlan6800sc8180*' -iname bdwlan.elf | head -n 1)
            if [ -n "$f" ]; then install -m 600 "$f" "$keep/board.bin"; fi
            umount /run/dell-win || true
          fi
        fi
        if [ ! -s "$keep/board.bin" ]; then
          echo "no Wi-Fi board file (Windows partition missing or no bdwlan.elf)"; exit 0
        fi
        d=/run/dell-fw/ath11k/QCA6390/hw2.0
        mkdir -p /run/dell-fw
        cp -rL /run/current-system/firmware/. /run/dell-fw/
        chmod -R u+w /run/dell-fw
        mkdir -p "$d"
        cp "$keep/board.bin" "$d/board.bin"
        echo -n /run/dell-fw > /sys/module/firmware_class/parameters/path
        # ath11k gave up at probe time without a board file: probe again.
        if ! ls /sys/class/ieee80211 2>/dev/null | grep -q .; then
          modprobe -r ath11k_pci || true
          modprobe ath11k_pci
        fi
      '';
    };
  })

  # The zap shader, the video codec firmware and the ADSP image exist only in
  # the Windows driver store.
  # Fetched from the Windows partition (read-only) at every boot; a copy is
  # kept in /var/lib/dell-firmware (never in the Nix store) and used when
  # Windows cannot be mounted (e.g. dirty after a resize, or a future Windows
  # update moving things). Runs before the display manager so it finds the
  # GPU.
  (lib.mkIf cfg.firmware.fromWindows {
    systemd.services.dell-gpu-firmware = {
      description = "Fetch the GPU and ADSP firmware (Windows partition, else the SSD copy) and load msm";
      wantedBy = [ "multi-user.target" ];
      before = [ "display-manager.service" ];
      path = with pkgs; [
        coreutils
        util-linux
        findutils
        kmod
        diffutils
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
          # Video codec (Venus) firmware: same driver package as the zap shader.
          vss=$(find $repo -maxdepth 2 -ipath '*qcdx8180*' -name qcvss8180.mbn | head -n 1)
          if [ -n "$zap" ]; then cp "$zap" "$d/"; fi
          if [ -n "$vss" ]; then cp "$vss" "$d/"; fi
          if [ -n "$adsp" ]; then cp "$adsp" "$d/"; fi
          if [ -n "$cdsp" ]; then cp "$cdsp" "$d/"; fi
          umount /run/dell-win || true
        else
          echo "Windows partition not usable"
        fi
        install -d -m 700 "$keep"
        for f in qcdxkmsuc8180.mbn qcadsp8180.mbn qccdsp8180.mbn qcvss8180.mbn; do
          if [ -e "$d/$f" ]; then
            cmp -s "$d/$f" "$keep/$f" || install -m 600 "$d/$f" "$keep/$f"
          elif [ -f "$keep/$f" ]; then
            cp "$keep/$f" "$d/" && echo "$f from $keep"
          fi
        done
        if [ ! -e "$d/qcdxkmsuc8180.mbn" ]; then echo "qcdxkmsuc8180.mbn not found"; exit 0; fi
        echo -n /run/dell-fw > /sys/module/firmware_class/parameters/path
        modprobe msm
        # The video codec waited for its firmware too (only with a device
        # tree that has video-codec@aa00000).
        if [ -e "$d/qcvss8180.mbn" ] && [ -e /proc/device-tree/soc/video-codec@aa00000 ]; then
          modprobe venus-core || true
        fi
        # Only does anything when the device tree enables remoteproc@17300000.
        if [ -e "$d/qcadsp8180.mbn" ]; then modprobe qcom_q6v5_pas || true; fi
      '';
    };
  })
]
