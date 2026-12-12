{ lib, brand }:
let
  paletteRoles = isDark:
    let
      p = if isDark then brand.dark else brand.light;
      roles = {
        canvas = p.base00;
        surface = if isDark then p.base01 else p.base07;
        sunken = p.base01;
        hover = p.base02;
        divider = p.base02;
        outline = p.base03;
        muted = p.base04;
        text = p.base05;
        strong = p.base06;
        accent = p.base0D;
        "accent-hover" = p.base09;
        danger = p.base08;
        success = p.base0B;
        warning = p.base0A;
        info = p.base0C;
      };
    in
    roles;
  declarations = render: roles:
    lib.concatStringsSep "\n" (lib.mapAttrsToList (name: value: "--brand-${name}: ${render name value};") roles);
  light = paletteRoles false;
  dark = paletteRoles true;
in
{
  light = declarations (_: value: "#${value}") light;
  dark = declarations (_: value: "#${value}") dark;
  adaptive = declarations (name: value: "light-dark(#${value}, #${dark.${name}})") light;
  rgb = isDark: name:
    let
      color = (paletteRoles isDark).${name};
      channel = offset: toString (lib.fromHexString (builtins.substring offset 2 color));
    in "${channel 0} ${channel 2} ${channel 4}";
}
