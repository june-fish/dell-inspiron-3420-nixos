# Sourced by NixOS stage-1 before udev/root-device discovery.
# /proc, /sys, /dev and /run are mounted; BusyBox is in PATH.
case " $(cat /proc/cmdline) " in
  *" dell.bootprobe=continue "*) ;;
  *)
    mkdir -p /run/dell-boot-probe
    dmesg > /run/dell-boot-probe/dmesg.txt
    {
      echo '=== DELL DT INITRAMFS REACHED ==='
      uname -a
      echo '--- command line ---'
      cat /proc/cmdline
      echo '--- model ---'
      if [ -r /proc/device-tree/model ]; then
        tr -d '\000' < /proc/device-tree/model
        echo
      else
        echo 'ERROR: no device tree model!'
      fi
      echo '--- CPUs online ---'
      cat /sys/devices/system/cpu/online
      echo '--- interrupts ---'
      cat /proc/interrupts
      echo '--- memory map ---'
      cat /proc/iomem
      echo '--- mounts ---'
      cat /proc/mounts
    } > /run/dell-boot-probe/platform.txt 2>&1

    # No disk, network or keyboard is required. Record the screen with a camera.
    # Page once, then retain the success marker/heartbeat instead of scrolling
    # forever. Logs are RAM-only and disappear at power-off.
    for log in /run/dell-boot-probe/usb.txt /run/dell-boot-probe/platform.txt /run/dell-boot-probe/dmesg.txt; do
      [ -r "$log" ] || continue
      total=$(wc -l < "$log")
      first=1
      while [ "$first" -le "$total" ]; do
        last=$((first + 17))
        printf '\033[2J\033[H'
        echo "DELL BOOT PROBE: $log lines $first-$last of $total"
        sed -n "${first},${last}p" "$log"
        echo 'Next page in 5 seconds. Record video to capture every page.'
        sleep 5
        first=$((last + 1))
      done
    done
    printf '\033[2J\033[H'
    echo '=== DELL DT INITRAMFS REACHED ==='
    echo 'Logs captured in /run/dell-boot-probe (RAM only).'
    echo 'Diagnostic hold: deliberately NOT waiting for USB/root filesystem.'
    echo 'USB-test entries attempt USB-A; baseline DT has no storage/network/keyboard.'
    echo 'Power off manually when finished; no automatic reboot.'
    while :; do
      echo "alive: $(cat /proc/uptime); CPUs: $(cat /sys/devices/system/cpu/online)"
      sleep 30
    done
    ;;
esac
