{ pkgs, brand }:
let
  inherit (pkgs) lib;
  type = import ../../branding/_typography.nix { inherit pkgs brand; };
  palette = import ../../branding/_palette-css.nix { inherit lib brand; };
  wordmark = if brand.authentikWordmark != null then brand.authentikWordmark else brand.wordmark;
  css =
    type.face "/static/dist/valhallishe/inter.woff2"
    + ''
      :root {
        ${type.variables}
        ${palette.light}
      }
      :root[data-theme="dark"] {
        ${palette.dark}
      }
      :root:root,
      :host {
        --pf-global--FontFamily--sans-serif: var(--brand-font-family);
        --pf-global--FontFamily--heading--sans-serif: var(--brand-font-family);
        --pf-global--FontFamily--redhat-updated--sans-serif: var(--brand-font-family);
        --pf-global--FontFamily--redhat-updated--heading--sans-serif: var(--brand-font-family);
        --pf-global--FontSize--md: var(--brand-size-body);
        --pf-global--FontSize--sm: var(--brand-size-small);
        --pf-global--FontSize--xs: var(--brand-size-caption);
        --pf-global--FontSize--2xl: var(--brand-size-heading);
        --pf-global--FontWeight--normal: var(--brand-weight-regular);
        --pf-global--FontWeight--semi-bold: var(--brand-weight-semibold);
        --pf-global--FontWeight--bold: var(--brand-weight-bold);
        --pf-global--Color--100: var(--brand-text);
        --pf-global--Color--200: var(--brand-muted);
        --pf-global--BackgroundColor--100: var(--brand-surface);
        --pf-global--BackgroundColor--150: var(--brand-canvas);
        --pf-global--BackgroundColor--200: var(--brand-sunken);
        --pf-global--BackgroundColor--300: var(--brand-hover);
        --pf-global--BorderColor--100: var(--brand-divider);
        --pf-global--BorderColor--200: var(--brand-outline);
        --pf-global--link--Color: var(--brand-accent);
        --pf-global--link--Color--hover: var(--brand-accent-hover);
        --pf-global--primary-color--100: var(--brand-accent);
        --pf-global--primary-color--200: var(--brand-accent-hover);
      }
      body {
        ${type.body}
        background-color: var(--brand-canvas);
        color: var(--brand-text);
      }
    ''
    + builtins.readFile ../../../themes/authentik/theme.css;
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
