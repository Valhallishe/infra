{ lib, ... }:
{
  options.services.forgejo = import ../../../lib/service-option.nix { inherit lib; };
}
