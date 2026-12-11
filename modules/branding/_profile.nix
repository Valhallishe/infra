{ lib, ... }:
let
  inherit (lib) mkOption types;
  palette = types.attrsOf (types.strMatching "[0-9a-fA-F]{6}");
  hsluv = import ../../lib/hsluv.nix { inherit lib; };
  lightness = {
    canvas = 8;
    surface = 14;
    divider = 22;
    outline = 48;
    mid = 68;
    accentHover = 78;
    text = 88;
    strong = 98;
  };
  saturation = {
    neutral = 8;
    accent = 82;
  };
  neutralHue = 45;
  makePalette =
    isDark:
    let
      color =
        hue: saturation: stop:
        hsluv {
          inherit hue saturation;
          lightness = if isDark then lightness.${stop} else 100 - lightness.${stop};
        };
      neutral = color neutralHue saturation.neutral;
      accent = hue: color hue saturation.accent "mid";
    in
    {
      base00 = neutral "canvas";
      base01 = neutral "surface";
      base02 = neutral "divider";
      base03 = neutral "outline";
      base04 = neutral "mid";
      base05 = neutral "text";
      base06 = neutral "strong";
      # The light theme also uses base07 for raised surfaces.
      base07 = hsluv {
        hue = neutralHue;
        saturation = saturation.neutral;
        lightness = lightness.strong;
      };
      base08 = accent 12;
      base09 = color 42 saturation.accent "accentHover";
      base0A = accent 58;
      base0B = accent 115;
      base0C = accent 175;
      base0D = accent 34;
      base0E = accent 305;
      base0F = accent 26;
    };
in
{
  options.infra.branding = mkOption {
    type = types.attrsOf (
      types.submodule {
        options = {
          name = mkOption { type = types.str; };
          wordmark = mkOption { type = types.path; };
          authentikWordmark = mkOption {
            type = types.nullOr types.path;
            default = null;
          };
          symbol = mkOption { type = types.path; };
          background = mkOption { type = types.path; };
          dark = mkOption { type = palette; };
          light = mkOption { type = palette; };
          typography = mkOption {
            type = types.submodule {
              options = {
                family = mkOption { type = types.str; };
                package = mkOption { type = types.str; };
                webFont = mkOption {
                  type = types.submodule {
                    options = {
                      url = mkOption { type = types.str; };
                      hash = mkOption { type = types.str; };
                    };
                  };
                };
                sizes = mkOption { type = types.attrsOf types.ints.positive; };
                weights = mkOption { type = types.attrsOf types.ints.positive; };
                lineHeights = mkOption { type = types.attrsOf types.float; };
              };
            };
          };
        };
      }
    );
  };
  config.infra.branding.valhallishe = {
    name = "Valhallishe";
    wordmark = ./assets/valhallishe-logo.svg;
    authentikWordmark = ./assets/valhallishe-authentik-logo.svg;
    symbol = ./assets/valhallishe-symbol.svg;
    background = ./assets/background.svg;
    dark = makePalette true;
    light = makePalette false;
    typography = {
      family = "Inter";
      package = "inter";
      webFont = {
        url = "https://raw.githubusercontent.com/rsms/inter/v4.1/docs/font-files/InterVariable.woff2";
        hash = "sha256-aTt31PMu6bi/yZVYm1+tXpmt8oMnOGYfVAL5l4QpqOM=";
      };
      sizes = {
        caption = 13;
        small = 14;
        body = 16;
        heading = 24;
      };
      weights = {
        regular = 400;
        medium = 500;
        semibold = 600;
        bold = 700;
      };
      lineHeights = {
        body = 1.5;
        heading = 1.25;
      };
    };
  };
}
