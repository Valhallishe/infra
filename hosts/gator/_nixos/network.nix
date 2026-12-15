{
  networking.useDHCP = false;
  networking.useNetworkd = true;
  services.resolved.enable = true;
  systemd.services.wireguard-infra0 = {
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };
  systemd.network.networks."10-wan" = {
    matchConfig.MACAddress = "52:54:00:f4:a2:59";
    address = [ "135.126.45.92/32" ];
    routes = [
      {
        Gateway = "10.0.0.1";
        GatewayOnLink = true;
      }
    ];
    dns = [
      "77.88.8.8"
      "77.88.8.1"
    ];
  };
}
