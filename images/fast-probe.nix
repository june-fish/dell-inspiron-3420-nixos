# Small raw FAT/UEFI USB image. No NixOS root filesystem or installer closure.
{ pkgs, lib ? pkgs.lib, kernel, baselineDtb, usbDtbs, grubEfi }:
let
  initrd = pkgs.runCommand "dell-fast-probe-initrd" {
    nativeBuildInputs = with pkgs.buildPackages; [ cpio gzip ];
  } ''
    mkdir -p tree/bin tree/dev tree/proc tree/sys tree/run
    cp ${pkgs.pkgsStatic.busybox}/bin/busybox tree/bin/busybox
    cp ${../fast-probe-init} tree/init
    chmod 755 tree/init tree/bin/busybox
    for cmd in sh mount mkdir cat echo sleep dmesg tail basename grep poweroff reboot; do
      ln -s busybox tree/bin/$cmd
    done
    ( cd tree && find . -print0 | cpio --null -o -H newc 2>/dev/null ) | gzip -n -1 > $out
  '';
  # Shared bring-up arguments. Every probe entry uses the same cmdline so a
  # difference in behaviour can only come from the device tree.
  baseParams = "earlycon=efifb console=tty0 keep_bootcon ignore_loglevel log_buf_len=8M panic=0 clk_ignore_unused pd_ignore_unused cpuidle.off=1 acpi=off";
  # dellboot12 froze silently between free_initmem() and run_init_process():
  # the last console line was "Freeing unused kernel memory" and the
  # unconditional "Run /init as init process" never appeared. These detectors
  # are already compiled into this kernel (SOFTLOCKUP_DETECTOR, DETECT_HUNG_TASK,
  # RCU_CPU_STALL_TIMEOUT), so shortening their thresholds turns that silent
  # wedge into a backtrace naming the stuck CPU without a kernel rebuild.
  stallParams = "watchdog_thresh=5 rcupdate.rcu_cpu_stall_timeout=10 hung_task_timeout_secs=20";
  # dellboot13 lost the panel before userspace, which makes the console useless
  # as evidence. Ask the initramfs to power the machine down after holding, so
  # "it switched itself off" reports success with no display at all. Keep the
  # hold short: dellboot14 and dellboot19 both ended before the power-off could
  # have shown up. 8 s puts it ~10 s after the blackout, inside any recording.
  # 25 s: every earlier "survivor" powered off about 8 s into userspace, i.e.
  # before the 10 s deferred-probe timeout, so none was ever seen past it.
  liveParams = "dell.poweroff=25";
  # Which DT actually booted has been ambiguous in several recordings. Name the
  # variant in GRUB before handing off, and pass it as dell.probe=<id> so the
  # initramfs banner can repeat it. The kernel ignores dell.probe.
  entry = { id, title, dtb, extra ? "", params ? baseParams, live ? liveParams }: ''
    menuentry '${title}' --id ${id} {
      echo 'Dell fast probe variant: ${id}'
      echo 'Device tree: ${dtb}'
      echo 'Kernel: ${kernelId}'
      sleep --verbose --interruptible 3
      linux /boot/Image ${params} ${stallParams}${lib.optionalString (live != "") " ${live}"} dell.probe=${id}${lib.optionalString (extra != "") " ${extra}"}
      devicetree /boot/dtb/${dtb}
      initrd /boot/initrd.gz
    }
  '';
  baselineDtbName = "sc8180xp-dell-inspiron-14-3420.dtb";
  # dellboot19 could not be attributed to a kernel build: the patched kernel's
  # only new message prints at the instant the panel dies, so "was the fix even
  # running?" was unanswerable. Put the kernel's store hash on screen during the
  # GRUB pause instead, where it is readable no matter what happens afterwards.
  kernelId = builtins.substring 0 8 (baseNameOf kernel);
  entries = [
    { id = "isolation"; title = "Dell fast: isolation (controller disabled)";
      dtb = "sc8180xp-dell-no-controller.dtb"; extra = "arm-smmu.disable_bypass=0"; }
    { id = "no-smmu"; title = "Dell fast: isolation (controller + SMMU disabled)";
      dtb = "sc8180xp-dell-no-smmu.dtb"; }
    { id = "no-clocks"; title = "Dell fast: isolation (controller + SMMU + clocks disabled)";
      dtb = "sc8180xp-dell-no-clocks.dtb"; }
    { id = "no-phys"; title = "Dell fast: isolation (controller + SMMU + PHYs disabled)";
      dtb = "sc8180xp-dell-no-phys.dtb"; }
    { id = "hsphy0"; title = "Dell fast: isolation (HS PHY0 only, no controller/SMMU)";
      dtb = "sc8180xp-dell-hsphy0.dtb"; }
    # dellboot14 ruled the HS PHYs out. These two split what no-clocks really
    # suppressed: every interconnect provider, and GCC.
    { id = "no-icc"; title = "Dell fast: isolation (no interconnect providers)";
      dtb = "sc8180xp-dell-no-icc.dtb"; }
    { id = "rpmh-only"; title = "Dell fast: isolation (RPMh only, no GCC)";
      dtb = "sc8180xp-dell-rpmh-only.dtb"; }
    { id = "no-rpmhpd"; title = "Dell fast: isolation (no RPMh power domains)";
      dtb = "sc8180xp-dell-no-rpmhpd.dtb"; }
    # apps_rsc is the one node that tracks the blackout across every run.
    # Split it: the core driver alone, then everything but its regulators.
    { id = "rsc-bare"; title = "Dell fast: isolation (RSC core only, no children)";
      dtb = "sc8180xp-dell-rsc-bare.dtb"; }
    { id = "no-rpmh-reg"; title = "Dell fast: isolation (no RPMh regulators)";
      dtb = "sc8180xp-dell-no-rpmh-reg.dtb"; }
    # rsc-bare plus exactly one child back. Everything else about the tree is
    # identical to a configuration that reaches userspace.
    { id = "rsc-cc-only"; title = "Dell fast: isolation (RSC + rpmhcc only)";
      dtb = "sc8180xp-dell-rsc-cc-only.dtb"; }
    { id = "rsc-bcm-only"; title = "Dell fast: isolation (RSC + BCM voter only)";
      dtb = "sc8180xp-dell-rsc-bcm-only.dtb"; }
    { id = "rsc-bcm-noicc"; title = "Dell fast: isolation (BCM voter, no interconnect)";
      dtb = "sc8180xp-dell-rsc-bcm-noicc.dtb"; }
    # The actual target: USB2 host with the interconnect path removed.
    { id = "usb-noicc"; title = "Dell fast: USB2 host, no interconnect/BCM voter";
      dtb = "sc8180xp-dell-usb-noicc.dtb";
      extra = "arm-smmu.disable_bypass=0 usbcore.autosuspend=-1 dell.usbtest=1"; }
    { id = "rsc-pd-only"; title = "Dell fast: isolation (RSC + rpmhpd only)";
      dtb = "sc8180xp-dell-rsc-pd-only.dtb"; }
    { id = "rsc-reg-only"; title = "Dell fast: isolation (RSC + regulators only)";
      dtb = "sc8180xp-dell-rsc-reg-only.dtb"; }
    # Both known causes removed: no interconnect path, no RPMh power domains.
    { id = "usb-lean"; title = "Dell fast: USB2 host, no interconnect, no rpmhpd";
      dtb = "sc8180xp-dell-usb-lean.dtb";
      extra = "arm-smmu.disable_bypass=0 usbcore.autosuspend=-1 dell.usbtest=1"; }
    # Same, with the SMMU out of the USB DMA path entirely.
    { id = "usb-lean-nosmmu"; title = "Dell fast: USB2 host, lean, no SMMU";
      dtb = "sc8180xp-dell-usb-lean-nosmmu.dtb";
      extra = "usbcore.autosuspend=-1 dell.usbtest=1"; }
    # Two DT hypotheses died in a row (dellboot15, dellboot16), each costing a
    # boot. Stop guessing which node to switch off and let the kernel name the
    # culprit: initcall_debug prints "calling %pS" before every initcall and a
    # probe line per device, at KERN_DEBUG, which ignore_loglevel lets through.
    # The last "calling" with no matching "returned" is the one that killed the
    # panel. Same no-phys DT as the confirmed blackout, one extra parameter.
    { id = "trace"; title = "Dell fast: TRACE initcalls (no-phys DT)";
      dtb = "sc8180xp-dell-no-phys.dtb"; extra = "initcall_debug"; }
    { id = "usb"; title = "Dell fast: USB2 host";
      dtb = "sc8180xp-dell-usb.dtb";
      extra = "arm-smmu.disable_bypass=0 usbcore.autosuspend=-1 dell.usbtest=1"; }
    # The anchor: if this stops booting, the problem is not in a USB DT. Keep
    # its original minimal cmdline and its manual hold, so its behaviour stays
    # comparable with every earlier recording.
    { id = "baseline"; title = "Dell fast: known-working minimal DT";
      dtb = baselineDtbName; live = "";
      params = "earlycon=efifb console=tty0 keep_bootcon ignore_loglevel log_buf_len=8M panic=0 acpi=off"; }
  ];
  # Neither the internal nor a USB keyboard works in this firmware's GRUB, so
  # the default entry is the ONLY reachable one. Rather than reflash for each
  # test, advance the default on every boot: power-cycling now walks the list.
  # GRUB script has no arithmetic, hence the explicit chain. If save_env fails
  # (read-only medium, no writable env block) rotate stays unset and slot 0
  # boots every time, which is exactly the old fixed-default behaviour.
  # no-clocks first as a positive control: it is the only configuration known
  # to survive, and it has never been re-run on the current kernel. If it now
  # fails too, something unrelated changed and no comparison below is valid.
  # rsc-bare first: it reaches userspace, so it doubles as the positive control
  # and confirms the run is reproducible before the two real tests.
  # The goal shot first, then the mechanism question, then the control.
  # Discriminator first, then the goal shot that depends on its answer, then
  # the alternative suspect.
  # Both display causes are solved; the remaining question is USB DMA. Two
  # slots only, so each power-cycle alternates between the two candidates
  # rather than spending a boot on an already-answered isolation test.
  # dellboot24 answered the rsc-bare control (it outlives the deferred-probe
  # timeout and powers itself off), so it is out of the rotation. nosmmu goes
  # first: usb-lean's only kernel complaint is an SMMU context fault.
  rotation = [ "usb-lean-nosmmu" "usb-lean" ];
  rotateStep = i: id: let next = toString (if i + 1 < builtins.length rotation then i + 1 else 0); in ''
    ${if i == 0 then "if" else "elif"} [ "$rotate" = "${toString i}" ]; then
      set default=${id}
      set rotate=${next}
  '';
  grubConfig = pkgs.writeText "dell-fast-probe-grub.cfg" ''
    set timeout=10
    terminal_output console
    set gfxpayload=keep

    load_env
${lib.concatStringsSep "" (lib.imap0 rotateStep rotation)}else
  set default=${builtins.head rotation}
  set rotate=1
fi
    save_env rotate
    echo "Auto-rotating default; next boot runs slot $rotate"

${lib.concatMapStrings entry entries}  '';
  # Reuse the GRUB EFI binary from the full ISO, but give it a self-contained
  # FAT filesystem and a menu with short paths (no NixOS store closure).
  image = pkgs.runCommand "dell-fast-probe-usb.img" {
    nativeBuildInputs = with pkgs.buildPackages; [ dosfstools mtools grub2_efi ];
  } ''
    mkdir -p efi/EFI/BOOT efi/boot/dtb
    cp ${grubEfi}/EFI/BOOT/BOOTAA64.EFI efi/EFI/BOOT/
    cp ${grubConfig} efi/EFI/BOOT/grub.cfg
    grub-script-check efi/EFI/BOOT/grub.cfg
    # Writable 1024-byte env block that save_env updates in place.
    grub-editenv efi/EFI/BOOT/grubenv create
    grub-editenv efi/EFI/BOOT/grubenv set rotate=0
    touch efi/EFI/dell-boot-probe
    cp ${kernel}/Image efi/boot/Image
    cp ${baselineDtb}/qcom/${baselineDtbName} efi/boot/dtb/
    # Copy exactly the DTBs the menu references, so a new entry cannot
    # ship a menu line pointing at a file that is not on the image.
    cp ${lib.concatMapStringsSep " " (e: "${usbDtbs}/${e.dtb}") (lib.filter (e: e.dtb != baselineDtbName) entries)} efi/boot/dtb/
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
