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
  environment.sessionVariables.FD_MESA_DEBUG = lib.mkDefault "noubwc";
}
