# Sourced before the original stage-1 probe; only changes the USB test entries.
case " $(cat /proc/cmdline) " in
  *" dell.usbtest=1 "*)
    # Avoid stage-1's /dev/kmsg logging prefixes and literal ANSI escapes.
    # The baseline entry still retains its original early-console behaviour.
    if [ -c /dev/tty1 ]; then
      exec </dev/tty1 >/dev/tty1 2>&1
    fi
    echo 'USB-A test: waiting 15 seconds for built-in drivers/enumeration...'
    echo 'Use the USB-A connector. USB-C is NOT enabled by this DT.'
    sleep 15
    mkdir -p /run/dell-boot-probe /sys/kernel/debug
    mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null || true
    {
      echo '=== USB-A TEST ==='
      echo '--- deferred probes ---'
      cat /sys/kernel/debug/devices_deferred 2>/dev/null
      echo '--- USB devices ---'
      for device in /sys/bus/usb/devices/*; do
        [ -r "$device/idVendor" ] || continue
        echo "$device"
        for field in idVendor idProduct manufacturer product speed; do
          [ -r "$device/$field" ] && echo "  $field: $(cat "$device/$field")"
        done
      done
      echo '--- input devices ---'
      cat /proc/bus/input/devices
      echo '--- block devices (do not assume every disk is USB) ---'
      cat /proc/partitions
      echo '--- IOMMU groups ---'
      ls -l /sys/kernel/iommu_groups/*/devices/ 2>/dev/null
      echo '--- USB/PHY/clock/power/IOMMU log ---'
      dmesg | grep -Ei 'usb|xhci|dwc3|phy|smmu|iommu|rpmh|cmd.db|regulator|defer|gcc|interconnect|error|fail'
    } > /run/dell-boot-probe/usb.txt 2>&1
    # Extra snapshots stay in RAM, for copying manually once USB storage works.
    cat /sys/kernel/debug/clk/clk_summary > /run/dell-boot-probe/clocks.txt 2>/dev/null || true
    cat /sys/kernel/debug/regulator/regulator_summary > /run/dell-boot-probe/regulators.txt 2>/dev/null || true
    cat /sys/kernel/debug/cmd-db > /run/dell-boot-probe/cmd-db.txt 2>/dev/null || true
    dmesg > /run/dell-boot-probe/dmesg.txt
    case " $(cat /proc/cmdline) " in
      *" dell.usbshell=1 "*)
        cat /run/dell-boot-probe/usb.txt
        echo 'USB initramfs shell: needs a working USB keyboard. Exit starts the log pager.'
        # Do not auto-mount or write to any disk. Baseline camera capture remains
        # available if enumeration fails; use the non-shell test in that case.
        setsid /bin/sh -c 'exec /bin/sh </dev/tty1 >/dev/tty1 2>&1'
        ;;
    esac
    ;;
esac
