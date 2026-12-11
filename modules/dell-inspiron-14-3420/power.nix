# Power management, the hardware watchdog, and a systemd workaround.
{ config, lib, pkgs, ... }:
{
  # The APSS watchdog (in the device tree since the thermal tree): systemd
  # feeds it, a hung system or a hung shutdown resets. Hardware maximum 32 s.
  systemd.settings.Manager.RuntimeWatchdogSec = lib.mkDefault "20s";
  systemd.settings.Manager.RebootWatchdogSec = lib.mkDefault "30s";

  # s2idle is the only sleep state (no PSCI system suspend). Whether to allow
  # suspend at all is up to the configuration (systemd.sleep.settings).
  systemd.sleep.settings.Sleep.SuspendState = "freeze";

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

  # schedutil's rate limit defaults to 1 ms here (the cpufreq driver reports
  # no transition latency). Since the CPUs vote DDR/L3 bandwidth per
  # frequency (usb-test/cpubw), frequency changes take the slow path: a
  # kernel thread per cluster, an interconnect update and an RPMh request
  # each. Under light activity that was ~210 bandwidth changes, ~45 RPMh
  # requests and ~70 governor-thread wakeups a second (2026-12-11, traced);
  # with 10 ms about half of each. At a fully idle login screen it makes no
  # measurable difference. Ramp-up is delayed by at most 10 ms.
  systemd.services.dell-cpufreq-rate-limit = {
    description = "schedutil rate limit 10 ms";
    wantedBy = [ "multi-user.target" ];
    after = [ "multi-user.target" ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = ''
      for f in /sys/devices/system/cpu/cpufreq/policy*/schedutil/rate_limit_us; do
        [ -e "$f" ] && echo 10000 > "$f"
      done
      true
    '';
  };

  # Not specific to this machine, but it costs most of a core here: systemd
  # 260's udevd decides whether its rules changed by comparing stat records
  # keyed by path, but the check keys them by the resolved path (the store)
  # and the loader by the path it opened (/etc/udev/rules.d/...). With
  # NixOS's symlinked rules.d the two never match, so udevd re-parsed every
  # rules file about once a second: 87 % of a core at an idle login screen
  # (BOOT-RESULTS.md, 2026-10-16; docs/systemd-udevd-rules-reload-loop.md).
  # A real directory of copies makes the two paths identical. setup-etc only
  # warns about the directory afterwards.
  system.activationScripts.udev-rules-realdir = lib.stringAfter [ "etc" ] ''
    if [ -d /etc/static/udev/rules.d ]; then
      rm -rf /etc/udev/rules.d
      mkdir -p /etc/udev/rules.d
      cp -L /etc/static/udev/rules.d/* /etc/udev/rules.d/
    fi
  '';
}
