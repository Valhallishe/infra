{ pkgs, name, serviceAddress, gatewaySources, awgInterface, uplinkInterface, linkSubnet, ports, httpsEgress ? false, tcpToAwgPeers ? [ ], hostTcpPorts ? [ ], localTcpRoutes ? [ ] }:
let
  inherit (pkgs) lib;
  hostIf = "svc-${name}";
  peerIf = "peer-${name}";
  table = "svc_${name}";
  portSet = lib.concatMapStringsSep ", " toString ports;
  sources = lib.concatStringsSep ", " gatewaySources;
  allowHost = lib.concatMapStringsSep "\n" (port: "iptables -I INPUT 1 -i ${hostIf} -s ${serviceAddress} -d ${linkSubnet}.1 -p tcp --dport ${toString port} -j ACCEPT") hostTcpPorts;
  revokeHost = lib.concatMapStringsSep "\n" (port: "iptables -D INPUT -i ${hostIf} -s ${serviceAddress} -d ${linkSubnet}.1 -p tcp --dport ${toString port} -j ACCEPT 2>/dev/null || :") hostTcpPorts;
  rules = pkgs.writeText "${name}-routed-nftables.conf" ''
    table inet ${table} {
      chain input {
        type filter hook input priority -30; policy accept;
        ${lib.optionalString (hostTcpPorts != [ ]) ''iifname "${hostIf}" ip saddr ${serviceAddress} ip daddr ${linkSubnet}.1 tcp dport { ${lib.concatMapStringsSep ", " toString hostTcpPorts} } accept
        ''}iifname "${hostIf}" counter drop
      }
      chain output {
        type filter hook output priority -30; policy accept;
        ${lib.optionalString (hostTcpPorts != [ ]) ''oifname "${hostIf}" ip daddr ${serviceAddress} ct state established,related accept
        ''}oifname "${hostIf}" counter drop
      }
      chain forward {
        type filter hook forward priority -30; policy accept;
        iifname "${hostIf}" ip saddr != ${serviceAddress} counter drop
        iifname "${hostIf}" ct state established,related accept
        iifname "${uplinkInterface}" oifname "${hostIf}" ip daddr ${serviceAddress} ct state established,related accept
        iifname "${awgInterface}" oifname "${hostIf}" ip saddr { ${sources} } ip daddr ${serviceAddress} tcp dport { ${portSet} } accept${lib.concatMapStrings (peer:
          "\n        iifname \"${hostIf}\" oifname \"${awgInterface}\" ip daddr ${peer.address} tcp dport ${toString peer.port} accept"
          + "\n        iifname \"${awgInterface}\" oifname \"${hostIf}\" ip saddr ${peer.address} ip daddr ${serviceAddress} ct state established,related accept"
        ) tcpToAwgPeers}
        ${lib.concatMapStringsSep "\n" (route: ''
          iifname "svc-${route.from.name}" oifname "svc-${route.to.name}" ip saddr ${route.from.address} ip daddr ${route.to.address} tcp dport ${toString route.port} ct state new,established accept
          iifname "svc-${route.to.name}" oifname "svc-${route.from.name}" ip saddr ${route.to.address} ip daddr ${route.from.address} tcp sport ${toString route.port} ct state established accept
        '') localTcpRoutes}
        ${lib.optionalString httpsEgress ''
        iifname "${hostIf}" ip daddr { 10.0.0.0/8, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16 } drop
        iifname "${hostIf}" oifname "${uplinkInterface}" tcp dport 443 accept
        iifname "${hostIf}" oifname "${uplinkInterface}" ip daddr 1.1.1.1 tcp dport 53 accept
        iifname "${hostIf}" oifname "${uplinkInterface}" ip daddr 1.1.1.1 udp dport 53 accept
        ''}
        iifname "${hostIf}" counter drop
        oifname "${hostIf}" counter drop
      }
      chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        ${lib.optionalString httpsEgress ''ip saddr ${serviceAddress} oifname "${uplinkInterface}" masquerade''}
      }
    }
  '';
  down = pkgs.writeShellScript "${name}-routed-network-down" ''
    set -eu
    export PATH=/usr/bin
    ${revokeHost}
    ip link del ${hostIf} 2>/dev/null || :
    nft delete table inet ${table} 2>/dev/null || :
  '';
  up = pkgs.writeShellScript "${name}-routed-network-up" ''
    set -euo pipefail
    export PATH=/usr/bin
    pid="''${1:?container PID required}"
    [[ "$pid" =~ ^[1-9][0-9]*$ ]]
    test -e "/proc/$pid/ns/net"
    ! ip link show ${hostIf} >/dev/null 2>&1
    ! nft list table inet ${table} >/dev/null 2>&1
    nft -c -f ${rules}
    nft -f ${rules}
    trap '${down}' ERR
    ${allowHost}
    ip link add ${hostIf} type veth peer name ${peerIf}
    ip link set ${peerIf} netns "$pid"
    ip addr add ${linkSubnet}.1/30 dev ${hostIf}
    ip link set ${hostIf} up
    nsenter -t "$pid" -n ip link set ${peerIf} name eth0
    nsenter -t "$pid" -n ip addr add ${linkSubnet}.2/30 dev eth0
    nsenter -t "$pid" -n ip addr add ${serviceAddress}/32 dev eth0
    nsenter -t "$pid" -n ip link set eth0 up
    nsenter -t "$pid" -n ip route add ${linkSubnet}.1/32 dev eth0 src ${serviceAddress}
    nsenter -t "$pid" -n ip route add default via ${linkSubnet}.1 src ${serviceAddress}
    ip route add ${serviceAddress}/32 dev ${hostIf}
    trap - ERR
  '';
in
pkgs.runCommand "${name}-routed-network" { } ''
  mkdir -p "$out/bin"
  ln -s ${up} "$out/bin/up"
  ln -s ${down} "$out/bin/down"
  ln -s ${rules} "$out/nftables.conf"
''
