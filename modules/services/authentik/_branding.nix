{ pkgs, brand }:
let
  inherit (pkgs) lib;
  type = import ../../branding/_typography.nix { inherit pkgs brand; };
  wordmark = if brand.authentikWordmark != null then brand.authentikWordmark else brand.wordmark;
  colors = builtins.attrNames brand.dark;
  lightColors = builtins.attrNames brand.light;
  css =
    type.face "/static/dist/valhallishe/inter.woff2"
    + ''
      :root {
        ${type.variables}
        --pf-global--FontFamily--sans-serif: var(--brand-font-family);
        --pf-global--FontFamily--heading--sans-serif: var(--brand-font-family);
        --pf-global--FontSize--md: var(--brand-size-body);
        --pf-global--FontSize--sm: var(--brand-size-small);
        --pf-global--FontSize--xs: var(--brand-size-caption);
      }
      body {
        ${type.body}
      }
    ''
    +
      lib.replaceStrings ((map (key: "#@${key}@") colors) ++ (map (key: "#@light-${key}@") lightColors))
        ((map (key: "#${brand.dark.${key}}") colors) ++ (map (key: "#${brand.light.${key}}") lightColors))
        (builtins.readFile ../../../themes/authentik/theme.css);
in
pkgs.runCommand "authentik-branding" { } ''
  mkdir -p "$out/assets" "$out/fonts"
  cp ${type.font} "$out/fonts/inter.woff2"
  cp ${
    pkgs.writeText "branding.json" (builtins.toJSON { inherit (brand) name; })
  } "$out/branding.json"
  cp ${pkgs.writeText "authentik.css" css} "$out/theme.css"
  cp ${wordmark} "$out/assets/logo.svg"
  cp ${brand.symbol} "$out/assets/symbol.svg"
  cp ${brand.background} "$out/assets/background.svg"
  cp ${../../../themes/authentik/apply.py} "$out/apply.py"
  cp ${../../../themes/authentik/restore.py} "$out/restore.py"
''
