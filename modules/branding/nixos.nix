{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  profile = config.infra.hosts.${config.networking.hostName}.branding or null;
  brand = config.infra.branding.${profile};
in
{
  imports = [ inputs.stylix.nixosModules.stylix ];
  config = lib.mkIf (profile != null) {
    stylix = {
      enable = true;
      autoEnable = false;
      targets.font-packages.enable = true;
      targets.fontconfig.enable = true;
      polarity = "dark";
      base16Scheme = brand.dark;
      fonts = {
        sansSerif = {
          name = brand.typography.family;
          package = pkgs.${brand.typography.package};
        };
        sizes.applications = brand.typography.sizes.body * 3 / 4;
      };
    };
  };
}
