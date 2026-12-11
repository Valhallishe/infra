# HSLuv to 8-bit sRGB. https://www.hsluv.org/math/
{ lib }:
let
  inherit (builtins) floor;
  pi = 3.141592653589793;
  pow = x: n: if n == 0 then 1.0 else x * pow x (n - 1);
  sine =
    angle:
    let
      x = angle - 2 * pi * floor ((angle + pi) / (2 * pi));
      terms = lib.range 1 11;
      series =
        builtins.foldl'
          (
            { sum, term }:
            n:
            let
              next = -term * x * x / ((2 * n) * (2 * n + 1));
            in
            {
              sum = sum + next;
              term = next;
            }
          )
          {
            sum = x;
            term = x;
          }
          terms;
    in
    series.sum;

  xyzToRgb = [
    {
      x = 3.240969941904521;
      y = -1.537383177570093;
      z = -0.498610760293;
    }
    {
      x = -0.96924363628087;
      y = 1.87596750150772;
      z = 0.041555057407175;
    }
    {
      x = 0.055630079696993;
      y = -0.20397695888897;
      z = 1.056971514242878;
    }
  ];

  # Compare against the linear-light value at each half-byte boundary.
  # Raising both sides to the fifth power avoids a fractional exponent in Nix.
  toByte =
    linear:
    let
      search =
        low: high:
        if low == high then
          low
        else
          let
            middle = (low + high) / 2;
            srgb = (middle + 0.5) / 255.0;
            above =
              if srgb <= 0.04045 then linear >= srgb / 12.92 else pow linear 5 >= pow ((srgb + 0.055) / 1.055) 12;
          in
          if above then search (middle + 1) high else search low middle;
    in
    search 0 255;
  digits = "0123456789abcdef";
  toHex =
    byte: builtins.substring (byte / 16) 1 digits + builtins.substring (lib.mod byte 16) 1 digits;
in
{
  hue,
  saturation,
  lightness,
}:
let
  radians = hue * pi / 180;
  uDirection = sine (radians + pi / 2);
  vDirection = sine radians;
  y = if lightness <= 8 then lightness / (24389.0 / 27) else pow ((lightness + 16) / 116.0) 3;
  uWhite = 0.19783000664283;
  vWhite = 0.46831999493879;

  # Along the hue ray, each linear RGB channel is a ratio of two affine
  # functions. Solve for the first channel to reach 0 or 1.
  channels = map (
    row:
    let
      numerator = u: v: y * (9 * row.x * u + 4 * row.y * v + row.z * (12 - 3 * u - 20 * v));
    in
    {
      offset = numerator uWhite vWhite;
      slope = y * ((9 * row.x - 3 * row.z) * uDirection + (4 * row.y - 20 * row.z) * vDirection);
    }
  ) xyzToRgb;
  limits = lib.concatMap (
    channel:
    lib.concatMap
      (
        bound:
        let
          slope = channel.slope - 4 * vDirection * bound;
        in
        lib.optional (slope != 0) ((4 * vWhite * bound - channel.offset) / slope)
      )
      [
        0
        1
      ]
  ) channels;
  positiveLimits = builtins.filter (limit: limit > 0) limits;
  distance =
    builtins.foldl' lib.min (builtins.head positiveLimits) (builtins.tail positiveLimits) * saturation
    / 100;
  rgb = map (
    channel: (channel.offset + channel.slope * distance) / (4 * (vWhite + vDirection * distance))
  ) channels;
in
if lightness <= 0 then
  "000000"
else if lightness >= 100 then
  "ffffff"
else
  builtins.concatStringsSep "" (map (linear: toHex (toByte linear)) rgb)
