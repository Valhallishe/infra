{ pkgs, forgejoPackage, instance, public, ssoUrl, execAuthentik, network, brand }:
let
  inherit (pkgs) lib;
  home = instance.storage.data.location;
  forgejo = "${lib.getExe forgejoPackage} --work-path ${home} --config ${home}/app.ini";
  hostNetwork = "${lib.getExe' pkgs.util-linux "nsenter"} -t 1 -n";
  resolver = pkgs.writeText "forgejo-resolv.conf" "nameserver 1.1.1.1\n";
  typography = import ../../branding/_typography.nix { inherit pkgs brand; };
  palette = import ../../branding/_palette-css.nix { inherit lib brand; };
  stylesheet = pkgs.writeText "forgejo-typography.css" ''
    ${typography.face "./inter.woff2"}
    :root {
      ${typography.variables}
      ${palette.light}
    }
    :root[data-theme$="-dark"] {
      ${palette.dark}
    }
    @media (prefers-color-scheme: dark) {
      :root[data-theme$="-auto"] {
        ${palette.dark}
      }
    }
    ${builtins.readFile ./theme.css}
    :root body {
      ${typography.body}
    }
  '';
  stylesheetVersion = builtins.substring 0 12 (baseNameOf (toString stylesheet));
  stylesheetLink = ''<link rel="stylesheet" href="{{AssetUrlPrefix}}/valhallishe/typography.css?v=${stylesheetVersion}">'';
  settings = pkgs.writeText "forgejo-app.ini" ''
    APP_NAME = Valhallishe Git
    RUN_MODE = prod

    [server]
    DOMAIN = ${public.hostname}
    ROOT_URL = ${public.url}/
    HTTP_ADDR = ${instance.overlayAddress}
    HTTP_PORT = ${toString instance.flows.http.port}
    DISABLE_SSH = true

    [database]
    DB_TYPE = sqlite3
    PATH = ${home}/forgejo.db

    [security]
    INSTALL_LOCK = true

    [service]
    ALLOW_ONLY_EXTERNAL_REGISTRATION = true
    REQUIRE_SIGNIN_VIEW = false
    ENABLE_INTERNAL_SIGNIN = false
    ENABLE_BASIC_AUTHENTICATION = false

    [repository]
    DEFAULT_PRIVATE = private
    DISABLE_MIGRATIONS = true

    [openid]
    ENABLE_OPENID_SIGNIN = false
    ENABLE_OPENID_SIGNUP = false

    [oauth2_client]
    ENABLE_AUTO_REGISTRATION = true
    ACCOUNT_LINKING = disabled
    OPENID_CONNECT_SCOPES = email profile

    [session]
    COOKIE_SECURE = true

    [actions]
    ENABLED = false
  '';
  prepare = pkgs.writeShellScript "forgejo-prepare" ''
    set -euo pipefail
    umask 077
    install -D -m 0644 ${stylesheet} ${home}/custom/public/assets/valhallishe/typography.css
    install -D -m 0644 ${typography.font} ${home}/custom/public/assets/valhallishe/inter.woff2
    mkdir -p ${home}/custom/templates/custom
    header=${home}/custom/templates/custom/header.tmpl
    header_new=$(mktemp "$header.XXXXXXXX")
    trap 'rm -f -- "$header_new"' EXIT
    if test -f "$header"; then
      ${lib.getExe pkgs.gnused} '/^<link rel="stylesheet" href="{{AssetUrlPrefix}}\/valhallishe\/typography\.css\(?v=[a-z0-9]\{12\}\)\?">$/d' "$header" > "$header_new"
    fi
    printf '%s\n' ${lib.escapeShellArg stylesheetLink} >> "$header_new"
    mv -f -- "$header_new" "$header"
    ${pkgs.python3}/bin/python3 ${./merge-settings.py} ${settings} ${home}/app.ini
    if ! test -s ${home}/client-secret; then
      ${lib.getExe pkgs.openssl} rand -hex 32 > ${home}/client-secret.tmp
      mv ${home}/client-secret.tmp ${home}/client-secret
    fi
  '';
  provision = pkgs.writeShellScript "forgejo-oidc-provider" ''
    set -euo pipefail
    ${pkgs.python3}/bin/python3 - <<'PY' | ${hostNetwork} ${execAuthentik} | ${pkgs.gnugrep}/bin/grep -F 'Forgejo OIDC configured'
    import json
    from pathlib import Path
    print('client_secret = ' + json.dumps(Path('${home}/client-secret').read_text().strip()))
    print('forgejo_url = ' + json.dumps('${public.url}'))
    print(Path('${./oidc.py}').read_text())
    PY
  '';
  connect = pkgs.writeShellScript "forgejo-network-up" ''
    set -euo pipefail
    ${hostNetwork} ${network}/bin/up "$$"
  '';
  configure = pkgs.writeShellScript "forgejo-oidc-client" ''
    set -euo pipefail
    ${forgejo} migrate
    sources=$(${forgejo} admin auth list)
    id=$(awk '$2 == "authentik" { print $1 }' <<< "$sources")
    args=(
      --name authentik
      --provider openidConnect
      --key forgejo
      --secret "$(cat ${home}/client-secret)"
      --auto-discover-url ${ssoUrl}/application/o/forgejo/.well-known/openid-configuration
    )
    if [[ -z "$id" ]]; then
      ${forgejo} admin auth add-oauth "''${args[@]}"
    else
      ${forgejo} admin auth update-oauth --id "$id" "''${args[@]}"
    fi
  '';
in {
  unit = pkgs.writeTextDir "nixarchserver-forgejo.service" ''
    [Unit]
    Description=Forgejo Git hosting
    Requires=nixarchserver-awg-service-addresses.service nixarchserver-authentik.service
    After=nixarchserver-awg-service-addresses.service nixarchserver-authentik.service

    [Service]
    DynamicUser=yes
    StateDirectory=${lib.removePrefix "/var/lib/" home}
    StateDirectoryMode=0700
    WorkingDirectory=${home}
    Environment=HOME=${home}
    Environment=PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.gawk pkgs.git pkgs.openssh ]}
    UMask=0077
    PrivateNetwork=yes
    BindReadOnlyPaths=${resolver}:/etc/resolv.conf
    ExecStartPre=${prepare}
    ExecStartPre=+${connect}
    ExecStartPre=+${provision}
    ExecStartPre=${configure}
    ExecStart=${forgejo} web
    ExecStopPost=+${hostNetwork} ${network}/bin/down
    Restart=on-failure
    RestartSec=10
  '';
}
