# Bluetooth: the QCA6390's Bluetooth half on uart13 (hci_qca).
#
# The controller has no address of its own: its NVM carries the vendor
# default (00:00:00:00:5a:ad), which the kernel refuses to use, so hci0 comes
# up "unconfigured" and BlueZ ignores it until it is given a public address.
# Windows does the same thing in its driver (RandomBTAddrEnabled: a random
# address kept in the registry). Here the address is derived from
# /etc/machine-id, so it is stable for an installation and differs between
# machines, or it can be set explicitly.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.hardware.dell-inspiron-14-3420;
  # Sets the address over the kernel's management socket once the controller
  # has finished its firmware download (btmgmt hangs without a terminal).
  setAddress = pkgs.runCommandCC "bt-public-addr" { } ''
    mkdir -p $out/bin
    $CC -O2 -Wall -Werror -o $out/bin/bt-public-addr ${./bt-public-addr.c}
  '';
in
{
  options.hardware.dell-inspiron-14-3420.bluetoothAddress = lib.mkOption {
    type = lib.types.nullOr (lib.types.strMatching "([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}");
    default = null;
    example = "02:11:22:33:44:55";
    description = ''
      Public address for the built-in Bluetooth controller. The default
      (null) derives a locally administered address from /etc/machine-id.
    '';
  };

  config = {
    # Only the UART-attached controller: USB adapters have their own address.
    services.udev.extraRules = ''
      ACTION=="add", SUBSYSTEM=="bluetooth", KERNEL=="hci[0-9]*", SUBSYSTEMS=="serial", TAG+="systemd", ENV{SYSTEMD_WANTS}+="dell-bt-address@%k.service"
    '';

    systemd.services."dell-bt-address@" = {
      description = "Give the built-in Bluetooth controller (%I) its address";
      serviceConfig.Type = "oneshot";
      scriptArgs = "%I";
      script = ''
        ${
          if cfg.bluetoothAddress != null then
            ''
              addr=${cfg.bluetoothAddress}
            ''
          else
            ''
              h=$(sha256sum /etc/machine-id | cut -c1-12)
              # first octet: locally administered, not a group address
              first=$(printf '%02x' $(( (0x''${h:0:2} & 0xfc) | 0x02 )))
              addr=$first$(echo "''${h:2}" | sed 's/../:&/g')
            ''
        }
        exec ${setAddress}/bin/bt-public-addr "$1" "$addr"
      '';
    };
  };
}
