# ALSA UCM profile for the headphones and the internal DMICs (ucm/).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Stock UCM tree plus the Dell profile from ucm/ucm2.
  dellUcm = pkgs.runCommand "dell-alsa-ucm2" { } ''
    cp -r ${pkgs.alsa-ucm-conf}/share/alsa/ucm2 $out
    chmod -R u+w $out
    cp -r ${../../ucm/ucm2}/. $out/
  '';
in
{
  # alsa-lib links the stock tree at build time, so point it at a merged copy
  # instead of overriding alsa-ucm-conf (which would rebuild everything above
  # it).
  environment.variables.ALSA_CONFIG_UCM2 = "${dellUcm}";
}
