{
  pkgs,
  brand,
  upstreamPort,
  themeCss ? null,
}:
let
  palette = import ./_palette-css.nix { inherit (pkgs) lib; inherit brand; };
  typography = import ./_typography.nix { inherit pkgs brand; };
  css = pkgs.writeText "service-typography.css" ''
    ${typography.face "/_infra/inter.woff2"}
    :root {
      ${typography.variables}
      ${palette.light}
    }
    :root.dark {
      ${palette.dark}
    }
    :root body {
      --font-sans: var(--brand-font-family);
      --default-font-family: var(--brand-font-family);
      --mantine-font-family: var(--brand-font-family);
      --font-weight-normal: var(--brand-weight-regular);
      --font-weight-medium: var(--brand-weight-medium);
      --font-weight-semibold: var(--brand-weight-semibold);
      --font-weight-bold: var(--brand-weight-bold);
      --text-xs: var(--brand-size-caption);
      --text-sm: var(--brand-size-small);
      --text-base: var(--brand-size-body);
      --text-2xl: var(--brand-size-heading);
      --text-base--line-height: var(--brand-leading-body);
      --text-2xl--line-height: var(--brand-leading-heading);
      ${typography.body}
    }
    :root :is(button, input, select, textarea) {
      font-family: var(--brand-font-family);
    }
    ${pkgs.lib.optionalString (themeCss != null) (builtins.readFile themeCss)}
  '';
  cssVersion = builtins.substring 0 12 (baseNameOf (toString css));
  config = pkgs.writeText "service-typography-nginx.conf" ''
    pid /tmp/nginx.pid;
    events {}
    http {
      client_body_temp_path /tmp/nginx-client;
      proxy_temp_path /tmp/nginx-proxy;
      fastcgi_temp_path /tmp/nginx-fastcgi;
      uwsgi_temp_path /tmp/nginx-uwsgi;
      scgi_temp_path /tmp/nginx-scgi;
      map $http_upgrade $connection_upgrade {
        default upgrade;
        "" close;
      }
      map $http_accept $upstream_encoding {
        ~*text/html "";
        default $http_accept_encoding;
      }
      server {
        listen 80;
        client_max_body_size 0;
        proxy_request_buffering off;
        proxy_buffering off;
        proxy_read_timeout 3600s;
        proxy_http_version 1.1;
        proxy_set_header Host $http_host;
        proxy_set_header X-Forwarded-Proto $http_x_forwarded_proto;
        proxy_set_header X-Forwarded-For $http_x_forwarded_for;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
        proxy_set_header Accept-Encoding $upstream_encoding;

        location = /_infra/typography.css {
          alias /opt/branding/typography.css;
          default_type text/css;
        }
        location = /_infra/inter.woff2 {
          alias /opt/branding/inter.woff2;
          default_type font/woff2;
        }
        location ^~ /api/ { proxy_pass http://127.0.0.1:${toString upstreamPort}; }
        location / {
          sub_filter '</head>' '<link rel="stylesheet" href="/_infra/typography.css?v=${cssVersion}"></head>';
          proxy_pass http://127.0.0.1:${toString upstreamPort};
        }
      }
    }
  '';
  image = "docker.io/library/nginx@sha256:65645c7bb6a0661892a8b03b89d0743208a18dd2f3f17a54ef4b76fb8e2f2a10";
in
{
  inherit image;
  args = ''
    --volume ${config}:/etc/nginx/nginx.conf:ro \
    --volume ${css}:/opt/branding/typography.css:ro \
    --volume ${typography.font}:/opt/branding/inter.woff2:ro \
    --entrypoint nginx ${image} -g 'daemon off;'
  '';
}
