#!/bin/sh
# gpu-ab.sh SECONDS VARIANT...   (run as root on the Dell, no june session logged in)
# Headless gnome-shell as june plus a scrolling terminal and nautilus, SECONDS
# per FD_MESA_DEBUG variant ("none" = unset). Prints CCU fault counts, GPU
# recoveries, GPU interrupts (work done) and whether the compositor started.
secs=$1; shift
n=0
irqs() { awk '/gpu-irq/ {print $2}' /proc/interrupts; }
cleanup() {
  pkill -9 -u june -f 'gnome-shell --headless' 2>/dev/null
  pkill -9 -u june kgx 2>/dev/null; pkill -9 -u june nautilus 2>/dev/null
  pkill -9 -u june -f 'dbus-daemon --nofork --print-address' 2>/dev/null
  sleep 3
}
cleanup
for v in "$@"; do
  n=$((n+1)); d=/tmp/gpu-ab-$$-$n
  [ "$v" = none ] && e="" || e="$v"
  f0=$(dmesg | grep -c "gpu fault.*TRANSLATION"); r0=$(dmesg | grep -c "hangcheck recover"); i0=$(irqs)
  runuser -u june -- env XDG_RUNTIME_DIR=$d FD_MESA_DEBUG="$e" GSK_RENDERER=ngl sh -c '
    mkdir -p $XDG_RUNTIME_DIR; chmod 700 $XDG_RUNTIME_DIR
    timeout '"$secs"' dbus-run-session -- sh -c "gnome-shell --headless --virtual-monitor 1920x1080 --wayland-display gpuab >$XDG_RUNTIME_DIR/shell.log 2>&1 & sleep 12; WAYLAND_DISPLAY=gpuab kgx -e sh -c \"while :; do date; ls -la /etc; sleep 0.05; done\" >$XDG_RUNTIME_DIR/app.log 2>&1 & WAYLAND_DISPLAY=gpuab nautilus >/dev/null 2>&1 & wait" 2>/dev/null' 2>/dev/null
  f1=$(dmesg | grep -c "gpu fault.*TRANSLATION"); r1=$(dmesg | grep -c "hangcheck recover"); i1=$(irqs)
  ok=yes; grep -q "Failed to create_socket" $d/shell.log 2>/dev/null && ok=NO
  iovas=$(dmesg | grep "gpu fault.*TRANSLATION" | tail -n $((f1-f0)) | grep -o "iova=[0-9a-f]*" | sed "s/iova=0*//" | sort -u | tr "\n" " ")
  [ $((f1-f0)) -gt 0 ] || iovas=
  echo "variant=$v secs=$secs faults=$((f1-f0)) recoveries=$((r1-r0)) gpu_irqs=$((i1-i0)) compositor_started=$ok iovas=$iovas"
  cleanup
  rm -rf $d
done
