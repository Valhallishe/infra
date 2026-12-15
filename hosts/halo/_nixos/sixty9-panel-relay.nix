{ config, pkgs, ... }:
let
  interface = config.infra.network.interface;
  halo = config.infra.nodes.halo.ip;
  gator = config.infra.nodes.gator.ip;
  archserver = config.infra.nodes.archserver.ip;
in
{
  networking.firewall.extraInputRules = ''
    iifname "${interface}" ip saddr ${gator} ip daddr ${halo} tcp dport { 13000, 13001 } accept
  '';

  systemd.sockets.sixty9-panel-relay = {
    description = "Private listener for the Gator panel proxy";
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "${halo}:13000";
      FreeBind = true;
    };
  };

  systemd.services.sixty9-panel-relay = {
    description = "Relay panel traffic from Gator to Archserver";
    serviceConfig = {
      ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd ${archserver}:3000";
      DynamicUser = true;
      NoNewPrivileges = true;
    };
  };

  systemd.sockets.sixty9-ssh-relay = {
    description = "Private SSH listener for Gator";
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "${halo}:13001";
      FreeBind = true;
    };
  };

  systemd.services.sixty9-ssh-relay = {
    description = "Relay SSH from Gator to Archserver";
    serviceConfig = {
      ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd ${archserver}:22";
      DynamicUser = true;
      NoNewPrivileges = true;
    };
  };
}
