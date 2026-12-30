{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config) infra;
  host = config.networking.hostName;
  instance = infra.hosts.${host}.services.aesgcmProxy or null;
  source = pkgs.fetchFromGitHub {
    owner = "Mercurygram";
    repo = "aesgcm-proxy";
    rev = "550c19aea0054a426df47b20f805e37201a8f3a5";
    hash = "sha256-dgaZlptehMT90UhrNcgrdMuM299opej3lQXQ8Y3WX5s=";
  };
  package = pkgs.rustPlatform.buildRustPackage {
    pname = "aesgcm-proxy";
    version = "0.1.0";
    src = source;
    cargoHash = "sha256-1d/lgjW73mY92PbB5KrvVdc+Nzpoy03Ht7btnLfMS/k=";
    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = [ pkgs.openssl ];
  };
in
{
  config = lib.mkIf (instance != null) {
    systemd.services.aesgcm-proxy = {
      description = "Mercurygram AES-GCM WebPush gateway";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        ExecStart = "${package}/bin/aesgcm-proxy";
        DynamicUser = true;
        Restart = "on-failure";
        RestartSec = 5;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ReadWritePaths = [ ];
        IPAddressDeny = "any";
        IPAddressAllow = [ "localhost" ];
        Environment = "LISTEN_ADDR=${instance.listenAddress}";
      };
    };
  };
}
