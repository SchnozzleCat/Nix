{
  pkgs,
  inputs,
}: let
  ue4-27 = pkgs.callPackage ./ue4-27.nix {};
in {
  inherit ue4-27;
  default = ue4-27;
}
