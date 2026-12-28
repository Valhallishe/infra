{
  lib,
  config,
  inputs,
  ...
}:
let
  infraConfig = config;
  ipv4 = import ./ipv4.nix { inherit lib; };
  inherit (lib) mkOption types;
  routeType = types.submodule {
    options = {
      domain = mkOption {
        type = types.nullOr (types.strMatching "[a-z0-9]([a-z0-9.-]*[a-z0-9])?");
        default = null;
      };
      pathPrefixes = mkOption {
        type = types.listOf (types.strMatching "/[a-zA-Z0-9/_-]+");
        default = [ ];
        description = "HTTP path prefixes to match before the host's fallback route.";
      };
      telegramSimplePush = mkOption {
        type = types.bool;
        default = false;
        description = "Translate Telegram Simple Push requests under /telegram/ for this Autopush endpoint.";
      };
      to = {
        host = mkOption { type = types.str; };
        service = mkOption { type = types.str; };
        flow = mkOption { type = types.str; };
      };
      listen = {
        protocol = mkOption {
          type = types.nullOr (
            types.enum [
              "http"
              "https"
              "tcp"
              "udp"
            ]
          );
          default = null;
        };
        port = mkOption {
          type = types.nullOr types.port;
          default = null;
        };
        tls = mkOption {
          type = types.nullOr (
            types.enum [
              "none"
              "terminate"
              "passthrough"
            ]
          );
          default = null;
        };
        acceptProxyProtocol = mkOption {
          type = types.bool;
          default = false;
        };
      };
    };
  };
  hostType = types.submodule (
    { name, ... }: {
      imports = [ (inputs.import-tree ../modules/services/_options) ];
      options = {
        node = mkOption {
          type = types.str;
          default = name;
        };
        branding = mkOption {
          type = types.nullOr types.str;
          default = null;
        };
        publicGateway = mkOption { type = types.str; };
        gateway.routes = mkOption {
          type = types.listOf routeType;
          default = [ ];
        };
        services.awg = import ./service-option.nix {
          inherit lib;
          options.peer = mkOption { type = types.str; };
        };
      };
    }
  );
  nodeType = lib.types.submodule (
    { config, name, ... }: {
      options = {
        hostId = lib.mkOption { type = lib.types.ints.positive; };
        mesh.role = lib.mkOption {
          type = lib.types.enum [ "client-only" "client-server" ];
          default = "client-only";
          description = "Whether this node participates in routed server mesh links.";
        };
        mesh.parent = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Mesh server carrying this client-only node.";
        };
        ip = lib.mkOption {
          type = lib.types.str;
          default = ipv4.address infraConfig.infra.network.subnet config.hostId;
        };
        serviceSubnet = lib.mkOption {
          type = lib.types.str;
          readOnly = true;
          default = "${ipv4.address infraConfig.infra.network.subnet (config.hostId * 256)}/24";
          description = "Reserved /24 for this host and its services.";
        };
        serviceHostIp = lib.mkOption {
          type = lib.types.str;
          readOnly = true;
          default = ipv4.address config.serviceSubnet 1;
          description = "Reserved host address in the service subnet.";
        };
        awg = {
          publicKey = lib.mkOption {
            type = lib.types.path;
            default = ../secrets + "/${name}-awg-public.age";
          };
          privateKey = lib.mkOption {
            type = lib.types.path;
            default = ../secrets + "/${name}-awg.age";
          };
          endpoint = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
          };
        };
      };
    }
  );
in
{
  options.infra = {
    network = {
      subnet = lib.mkOption {
        type = lib.types.str;
        description = "IPv4 CIDR for the infrastructure overlay.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 51825;
      };
      interface = lib.mkOption {
        type = lib.types.strMatching "[a-zA-Z0-9_-]{1,15}";
        default = "infra0";
      };
      obfuscation = lib.mkOption {
        type = lib.types.attrsOf lib.types.int;
        default = {
          Jc = 4;
          Jmin = 40;
          Jmax = 70;
          S1 = 37;
          S2 = 73;
          H1 = 52194021;
          H2 = 52194022;
          H3 = 52194023;
          H4 = 52194024;
        };
      };
    };
    systemStorage = mkOption {
      type = types.strMatching "/.*";
      default = "/var/lib/infra-services";
      description = "Reserved root for service system data on the main disk.";
    };
    fileStorage = mkOption {
      type = types.strMatching "/.*";
      description = "Root directory for bulk file storage.";
    };
    repository = lib.mkOption {
      type = lib.types.str;
      description = "Git repository used for infrastructure deployment.";
    };
    domain = lib.mkOption {
      type = lib.types.strMatching "[a-z0-9]([a-z0-9.-]*[a-z0-9])?";
      description = "Base domain for infrastructure services.";
    };
    nodes = lib.mkOption {
      default = { };
      type = lib.types.attrsOf nodeType;
      description = "Shared infrastructure nodes.";
    };
    hosts = mkOption {
      type = types.attrsOf hostType;
      default = { };
      description = "Host inventory, including deployed services and gateway routes.";
    };
  };
}
