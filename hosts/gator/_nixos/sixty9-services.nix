{ pkgs, ... }:
let
  docker = "${pkgs.docker}/bin/docker";
  compose =
    directory: "${pkgs.docker-compose}/bin/docker-compose --project-directory /srv/${directory}";
in
{
  virtualisation.docker = {
    enable = true;
    enableOnBoot = true;
    daemon.settings = {
      log-driver = "json-file";
      log-opts = {
        max-size = "10m";
        max-file = "3";
      };
    };
  };

  networking.firewall = {
    allowedTCPPorts = [
      80
      443
      2222
      6085
    ];
    allowedUDPPorts = [ 25512 ];
    interfaces.br-sixty9.allowedTCPPorts = [
      25610
      25621
    ];
  };

  # Docker's generic masquerade would select the point-to-point 169.254
  # address, which cannot be routed back across an intermediate mesh node.
  networking.nftables.tables.sixty9-mesh-nat = {
    family = "ip";
    content = ''
      chain postrouting {
        type nat hook postrouting priority srcnat - 1; policy accept;
        ip saddr 172.20.0.0/16 ip daddr 10.1.0.0/16 snat to 10.1.0.3
      }
    '';
  };

  systemd.services.sixty9-services = {
    description = "Remnanode and the sixty9.ru proxy and subscription services";
    wantedBy = [ "multi-user.target" ];
    requires = [ "docker.service" ];
    after = [
      "docker.service"
      "wireguard-infra0.service"
      "network-online.target"
    ];
    wants = [ "network-online.target" ];
    unitConfig.RequiresMountsFor = "/srv";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      TimeoutStartSec = "10min";
    };
    path = [ pkgs.docker ];
    script = ''
      if ! ${docker} network inspect proxy >/dev/null 2>&1; then
        ${docker} network create --subnet 172.20.0.0/16 --gateway 172.20.0.1 \
          --opt com.docker.network.bridge.name=br-sixty9 proxy
      fi
      chmod 0600 /srv/remnanode/.env /srv/subscription-page/.env
      # Match the users inside the cache and subscription warmer containers.
      chown -R 101:101 /srv/subscription-page/cache
      chown -R 1000:100 /srv/subscription-page/warmer-state
      # Nginx needs to check individual deny-list entries without listing them.
      chmod 0711 /srv/subscription-page/warmer-state/denied
      chown 1000:100 /srv/subscription-page/warm-config.json /srv/subscription-page/warm.py
      warm_config=$(mktemp)
      ${pkgs.jq}/bin/jq '.backend = "http://10.1.0.1:13000"' /srv/subscription-page/warm-config.json > "$warm_config"
      cat "$warm_config" > /srv/subscription-page/warm-config.json
      rm -f "$warm_config"
      install -m 0644 ${./proxy-nginx.conf} /srv/rus-nginx/nginx.conf
      install -m 0644 ${./subscription-nginx.conf} /srv/subscription-page/nginx.conf
      find /srv/caddy/site /srv/haproxy/certbot/www -type d -exec chmod 0755 {} +
      find /srv/caddy/site /srv/haproxy/certbot/www -type f -exec chmod 0644 {} +
      install -d /var/log/remnanode
      ${compose "remnanode"} up -d
      ${docker} container rm -f reverse-pl1-xray >/dev/null 2>&1 || true
      ${docker} run -d --name reverse-pl1-xray --network host --restart unless-stopped \
        --volume /etc/sixty9-reverse-pl1:/config:ro --entrypoint xray \
        remnawave/node@sha256:793f4ac52289f680ea2b12be8047e93f68b710c22ca93b52b9448a6fef7eaaa6 \
        run -config /config/config.json
      ${compose "subscription-page"} -f /srv/subscription-page/compose.json up -d
      ${compose "rus-nginx"} up -d
    '';
    preStop = ''
      ${compose "rus-nginx"} stop
      ${compose "subscription-page"} -f /srv/subscription-page/compose.json stop
      ${docker} stop reverse-pl1-xray
      ${compose "remnanode"} stop
    '';
  };

  systemd.sockets.sixty9-archserver-ssh = {
    description = "SSH access to Archserver over the Valhallishe mesh";
    wantedBy = [ "sockets.target" ];
    socketConfig.ListenStream = 6085;
  };

  systemd.services.sixty9-archserver-ssh = {
    description = "Forward SSH to Archserver over the Valhallishe mesh";
    after = [ "wireguard-infra0.service" ];
    serviceConfig.ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd 10.1.0.1:13001";
  };

  # Certbot renews the on-disk lineage. Nginx needs a graceful reload to read it.
  systemd.services.sixty9-proxy-reload = {
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${docker} exec rus-nginx nginx -s reload";
    };
    unitConfig.Requisite = "sixty9-services.service";
    after = [ "sixty9-services.service" ];
  };
  systemd.timers.sixty9-proxy-reload = {
    wantedBy = [ "timers.target" ];
    timerConfig.OnCalendar = "hourly";
  };
}
