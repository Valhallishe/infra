{ lib, ... }:
{
  options.services.aesgcmProxy = import ../../../lib/service-option.nix {
    inherit lib;
    options.listenAddress = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1:8001";
    };
  };
}
