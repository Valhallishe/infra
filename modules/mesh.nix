{ delib, config, lib, pkgs, ... }:
delib.module {
  name = "infra.mesh";
  nixos.always =
    let
      infra = config.infra;
      self = infra.nodes.${infra.awg.node};
      enabled = infra.awg.enable && self.mesh.role == "client-server";
      peers = lib.filterAttrs (name: node: name != infra.awg.node && node.mesh.role == "client-server") infra.nodes;
      clients = lib.filterAttrs (_: node: node.mesh.role == "client-only" && node.mesh.parent == infra.awg.node) infra.nodes;
      ifname = name: "mesh-${name}";
      linkAddress = peer:
        let low = lib.min self.hostId peer.hostId; high = lib.max self.hostId peer.hostId;
        in "169.254.${toString low}.${toString (high * 4 + (if self.hostId == low then 1 else 2))}/30";
      peerAddress = peer: builtins.head (lib.splitString ":" peer.awg.endpoint);
      mkLink = name: peer: {
        type = "amneziawg";
        ips = [ (linkAddress peer) "fe80::${toString self.hostId}/64" ];
        listenPort = 52000 + peer.hostId;
        privateKeyFile = config.age.secrets.awg-private.path;
        allowedIPsAsRoutes = false;
        extraOptions = infra.network.obfuscation;
        postSetup = ''
          ${pkgs.amneziawg-tools}/bin/awg set ${ifname name} peer "$(cat ${config.age.secrets."awg-peer-${name}".path})" allowed-ips 0.0.0.0/0,::/0 endpoint ${peerAddress peer}:${toString (52000 + self.hostId)} persistent-keepalive 25
        '';
      };
      interfaces = lib.mapAttrs' (name: peer: lib.nameValuePair (ifname name) (mkLink name peer)) peers;
    in
    {
      config = lib.mkIf enabled {
        assertions = [
          { assertion = self.hostId < 63 && lib.all (peer: peer.hostId < 63 && peer.awg.endpoint != null) (builtins.attrValues peers); message = "Mesh server IDs must be below 63 and have public endpoints."; }
          { assertion = lib.all (name: builtins.stringLength name <= 10) (builtins.attrNames peers); message = "Mesh node names must fit in Linux interface names (at most 10 characters)."; }
        ];
        age.secrets = lib.mapAttrs' (name: peer: lib.nameValuePair "awg-peer-${name}" { file = peer.awg.publicKey; }) peers;
        networking.wireguard.interfaces = interfaces;
        networking.firewall.allowedUDPPorts = map (peer: 52000 + peer.hostId) (builtins.attrValues peers);
        networking.firewall.trustedInterfaces = map ifname (builtins.attrNames peers);
        networking.firewall.extraForwardRules = lib.mkIf config.networking.firewall.filterForward (
          let
            transitInterfaces = [ infra.network.interface ] ++ map ifname (builtins.attrNames peers);
            interfaceSet = lib.concatMapStringsSep ", " builtins.toJSON transitInterfaces;
          in
          ''
            iifname { ${interfaceSet} } oifname { ${interfaceSet} } ip saddr ${infra.network.subnet} ip daddr ${infra.network.subnet} accept
          ''
        );
        services.babeld = {
          enable = true;
          interfaces = lib.mapAttrs' (name: _: lib.nameValuePair (ifname name) { type = "tunnel"; hello-interval = 2; }) peers;
          extraConfig = ''
            router-id 02:00:00:00:00:00:00:${lib.fixedWidthString 2 "0" (lib.toHexString self.hostId)}
            redistribute local ip ${self.ip}/32 metric 128
            redistribute local ip ${self.serviceHostIp}/32 metric 128
            redistribute ip ${self.serviceSubnet} proto 4 metric 128
            ${lib.concatMapStringsSep "\n" (node: ''
              redistribute ip ${node.ip}/32 proto 3 metric 128
              redistribute ip ${node.serviceSubnet} proto 3 metric 128
            '') (builtins.attrValues clients)}
            redistribute local deny
            redistribute deny
            in ip ${infra.network.subnet} allow
            in deny
            install ip ${infra.network.subnet} pref-src ${self.ip}
          '';
        };
        systemd.services.babeld.after = map (name: "wireguard-${ifname name}.service") (builtins.attrNames peers);
        systemd.services.infra-awg-service-addresses.script = lib.mkAfter ''
          ip route replace ${self.serviceSubnet} dev ${infra.network.interface} proto static
        '';
      };
    };
}
