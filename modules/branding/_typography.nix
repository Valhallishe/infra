{ pkgs, brand }:
let
  inherit (pkgs) lib;
  t = brand.typography;
  familyName = builtins.toJSON t.family;
  family = "${familyName}, system-ui, sans-serif";
  sizes = lib.mapAttrs (_: size: "${builtins.toJSON (size / 16.0)}rem") t.sizes;
  declarations =
    prefix: values:
    lib.concatStringsSep "\n" (
      lib.mapAttrsToList (name: value: "--brand-${prefix}-${name}: ${value};") values
    );
in
{
  inherit family sizes;
  font = pkgs.fetchurl {
    inherit (t.webFont) url hash;
  };
  face = url: ''
    @font-face {
      font-family: ${familyName};
      src: url(${builtins.toJSON url}) format("woff2");
      font-display: swap;
      font-weight: 100 900;
    }
  '';
  variables = ''
    --brand-font-family: ${family};
    ${declarations "size" sizes}
    ${declarations "weight" (lib.mapAttrs (_: toString) t.weights)}
    ${declarations "leading" (lib.mapAttrs (_: builtins.toJSON) t.lineHeights)}
  '';
  body = ''
    font-family: var(--brand-font-family);
    font-size: var(--brand-size-body);
    font-weight: var(--brand-weight-regular);
    line-height: var(--brand-leading-body);
  '';
}
