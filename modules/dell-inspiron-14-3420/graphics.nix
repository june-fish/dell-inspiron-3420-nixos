# Adreno 680 (freedreno/turnip) workarounds.
{ config, lib, pkgs, ... }:
{
  hardware.graphics.enable = lib.mkDefault true;

  # GTK 4 draws with Vulkan by default, i.e. Mesa's turnip on the Adreno 680,
  # which faults (CCU read translation faults) and garbles GNOME Web,
  # Settings and other GTK 4 apps. Its GL renderer on freedreno is clean.
  environment.sessionVariables.GSK_RENDERER = lib.mkDefault "ngl";
  # Freedreno's UBWC (compressed buffers) still faults: gnome-shell, GNOME
  # Console and Firefox took ~110 CCU read translation faults a minute and a
  # GPU reset about every 5 minutes, each stalling the desktop (2026-12-10).
  # noubwc stops most of the faults (BOOT-RESULTS.md, 2026-10-12) at some
  # bandwidth.
  #
  # 2026-12-11: UBWC was not the cause. The CCU faults are GMEM tile loads:
  # the Adreno 680 touches the start of the 64 KiB block that holds the
  # render target's first bytes, and faults when nothing is mapped there
  # (the kernel handed out page-aligned addresses). Fixed in the kernel with
  # msm.gem_iova_align=65536 (kernel.nix): 0 faults in 11 runs of
  # tools/gpu-ab.sh against 1-13 per run without it. FD_MESA_DEBUG=sysmem
  # also avoids them (no tile loads) and is the fallback if the parameter
  # ever has to go. noubwc is kept only because nobody has looked at UBWC
  # output by eye since; it made no difference to the fault counts.
  environment.sessionVariables.FD_MESA_DEBUG = lib.mkDefault "noubwc";
}
