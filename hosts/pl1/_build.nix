{ pkgs, topology }:
let
  inherit (pkgs) lib;
  self = topology.nodes.pl1;
  peers = lib.filterAttrs (name: node: name != "pl1" && node.mesh.role == "client-server") topology.nodes;
  clients = lib.filterAttrs (_: node: node.mesh.role == "client-only" && node.mesh.parent == "pl1") topology.nodes;
  wg = "${pkgs.amneziawg-tools}/bin/awg";
  go = "${pkgs.amneziawg-go}/bin/amneziawg-go";
  ip = "${pkgs.iproute2}/bin/ip";
  age = "${pkgs.age}/bin/age";
  decrypt = file: ''${age} -d -i /etc/ssh/ssh_host_ed25519_key ${file}'';
  address = peer:
    let low = lib.min self.hostId peer.hostId; high = lib.max self.hostId peer.hostId;
    in "169.254.${toString low}.${toString (high * 4 + (if self.hostId == low then 1 else 2))}/30";
  host = peer: builtins.head (lib.splitString ":" peer.awg.endpoint);
  keys = lib.concatStringsSep " " (lib.mapAttrsToList (key: value: "${lib.toLower key} ${toString value}") topology.network.obfuscation);
  identity = pkgs.writeShellScript "pl1-mesh-identity" ''
    set -eu
    for attempt in $(${pkgs.coreutils}/bin/seq 1 50); do
      if ${wg} show interfaces | ${pkgs.gnugrep}/bin/grep -qw infra0; then break; fi
      ${pkgs.coreutils}/bin/sleep 0.1
    done
    ${wg} set infra0 private-key <(${decrypt self.awg.privateKey}) listen-port ${toString topology.network.port} ${keys}
    ${lib.concatMapStringsSep "\n" (client: ''
      key=$(${decrypt client.awg.publicKey})
      ${wg} set infra0 peer "$key" allowed-ips ${client.ip}/32,${client.serviceSubnet}
      ${ip} route replace ${client.ip}/32 dev infra0
      ${ip} route replace ${client.serviceSubnet} dev infra0
    '') (builtins.attrValues clients)}
    ${ip} address replace ${self.ip}/32 dev infra0
    ${ip} address replace ${self.serviceHostIp}/32 dev infra0
    ${ip} link set up dev infra0
    ${ip} route replace ${self.serviceSubnet} dev infra0 proto static
  '';
  configure = pkgs.writeShellScript "pl1-mesh-configure" ''
    set -eu
    peer=$1
    iface="mesh-$peer"
    case "$peer" in
      ${lib.concatStringsSep "\n" (lib.mapAttrsToList (name: node: ''
        ${name}) address=${address node}; port=${toString (52000 + node.hostId)}; endpoint=${host node}:${toString (52000 + self.hostId)}; keyfile=${node.awg.publicKey} ;;
      '') peers)}
      *) exit 1 ;;
    esac
    for attempt in $(${pkgs.coreutils}/bin/seq 1 50); do
      if ${wg} show interfaces | ${pkgs.gnugrep}/bin/grep -qw "$iface"; then break; fi
      ${pkgs.coreutils}/bin/sleep 0.1
    done
    key=$(${age} -d -i /etc/ssh/ssh_host_ed25519_key "$keyfile")
    ${wg} set "$iface" private-key <(${decrypt self.awg.privateKey}) listen-port "$port" ${keys} peer "$key" allowed-ips 0.0.0.0/0,::/0 endpoint "$endpoint" persistent-keepalive 25
    ${ip} address replace "$address" dev "$iface"
    ${ip} -6 address replace fe80::${toString self.hostId}/64 dev "$iface" nodad
    ${ip} link set mtu 1420 up dev "$iface"
  '';
  babelConf = pkgs.writeText "pl1-babeld.conf" ''
    skip-kernel-setup true
    router-id 02:00:00:00:00:00:00:${lib.fixedWidthString 2 "0" (lib.toHexString self.hostId)}
    ${lib.concatStringsSep "\n" (map (name: "interface mesh-${name} type tunnel hello-interval 2") (builtins.attrNames peers))}
    redistribute local ip ${self.ip}/32 metric 128
    redistribute local ip ${self.serviceHostIp}/32 metric 128
    redistribute ip ${self.serviceSubnet} proto 4 metric 128
    ${lib.concatMapStringsSep "\n" (client: ''
      redistribute ip ${client.ip}/32 proto 3 metric 128
      redistribute ip ${client.serviceSubnet} proto 3 metric 128
    '') (builtins.attrValues clients)}
    redistribute local deny
    redistribute deny
    in ip ${topology.network.subnet} allow
    in deny
    install ip ${topology.network.subnet} pref-src ${self.ip}
  '';
  units = pkgs.runCommand "pl1-mesh-units" { } ''
    mkdir -p "$out/etc/systemd/system"
    cp ${./valhallishe-forward.service} "$out/etc/systemd/system/valhallishe-forward.service"
    cat > "$out/etc/systemd/system/valhallishe-infra0.service" <<'UNIT'
    [Unit]
    Description=Valhallishe PL1 identity and local service subnet
    Before=valhallishe-babel.service
    [Service]
    Type=simple
    ExecStart=${go} -f infra0
    ExecStartPost=${identity}
    ExecStopPost=-${ip} link delete infra0
    Restart=on-failure
    RestartSec=5
    [Install]
    WantedBy=multi-user.target
    UNIT
    cat > "$out/etc/systemd/system/valhallishe-mesh@.service" <<'UNIT'
    [Unit]
    Description=Valhallishe mesh link to %i
    After=network-online.target
    Wants=network-online.target
    [Service]
    Type=simple
    ExecStart=${go} -f mesh-%i
    ExecStartPost=${configure} %i
    ExecStopPost=-${ip} link delete mesh-%i
    Restart=on-failure
    RestartSec=5
    [Install]
    WantedBy=multi-user.target
    UNIT
    cat > "$out/etc/systemd/system/valhallishe-babel.service" <<'UNIT'
    [Unit]
    Description=Babel routing for the Valhallishe mesh
    After=valhallishe-infra0.service ${lib.concatMapStringsSep " " (name: "valhallishe-mesh@${name}.service") (builtins.attrNames peers)}
    [Service]
    Type=simple
    RuntimeDirectory=valhallishe-babel
    StateDirectory=valhallishe-babel
    ExecStart=${pkgs.babeld}/bin/babeld -c ${babelConf} -I /run/valhallishe-babel/babeld.pid -S /var/lib/valhallishe-babel/state
    Restart=on-failure
    RestartSec=5
    [Install]
    WantedBy=multi-user.target
    UNIT
  '';
  switch = pkgs.writeShellScriptBin "pl1-mesh-switch" ''
    set -euo pipefail
    export PATH=/usr/sbin:/usr/bin:/sbin:/bin
    mkdir -p /var/lib/valhallishe-mesh
    old=/var/lib/valhallishe-mesh/peers
    new=$(mktemp)
    trap 'rm -f "$new"' EXIT
    printf '%s\n' ${lib.escapeShellArgs (builtins.attrNames peers)} > "$new"
    if test -f "$old"; then
      while IFS= read -r peer; do
        grep -Fxq "$peer" "$new" || systemctl disable --now "valhallishe-mesh@$peer.service"
      done < "$old"
    fi
    while IFS= read -r peer; do
      rm -f "/etc/systemd/system/valhallishe-mesh@$peer.service"
    done < "$new"
    for file in ${units}/etc/systemd/system/*; do ln -sfn "$file" "/etc/systemd/system/''${file##*/}"; done
    systemctl daemon-reload
    systemctl enable valhallishe-infra0.service valhallishe-babel.service valhallishe-forward.service ${lib.concatMapStringsSep " " (name: "valhallishe-mesh@${name}.service") (builtins.attrNames peers)}
    printf '%s\n' 'net.ipv4.ip_forward=1' 'net.ipv4.conf.all.rp_filter=0' > /etc/sysctl.d/90-valhallishe-mesh.conf
    sysctl -p /etc/sysctl.d/90-valhallishe-mesh.conf
    systemctl restart valhallishe-forward.service
    systemctl restart valhallishe-infra0.service
    ${lib.concatMapStringsSep "\n" (name: "systemctl restart valhallishe-mesh@${name}.service") (builtins.attrNames peers)}
    systemctl restart valhallishe-babel.service
    install -m 0644 "$new" "$old"
  '';
in
pkgs.symlinkJoin { name = "pl1-mesh"; paths = [ units switch ]; }
