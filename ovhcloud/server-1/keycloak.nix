{ pkgs, config, ... }:
let
  cfg = config.services.keycloak;
  domain = "id.auth.how";
  admin-domain = "admin.id.auth.how";
  certDir = config.security.acme.certs.${domain}.directory;
in
{
  services.caddy.virtualHosts.${domain} = {
    x-expose = true;
    extraConfig = ''
      @public_paths path /realms/* /resources/* /.well-known/*  /lb-check*

      reverse_proxy @public_paths https://[::1]:${toString cfg.settings.https-port} {
        transport http {
          tls_server_name ${domain}
        }
      }
    '';
  };

  services.caddy.virtualHosts.${admin-domain} = {
    x-expose = false;
    extraConfig = ''
      reverse_proxy https://[::1]:${toString cfg.settings.https-port} {
        transport http {
          tls_server_name ${domain}
        }
      }
    '';
  };

  # The caddy module sets security.acme.certs.<useACMEHost>.group = services.caddy.group
  # ("caddy"), and acme chowns the cert dir acme:caddy with g=r. SupplementaryGroups
  # is a [Service] key — under unitConfig it lands in [Unit] and systemd ignores it.
  systemd.services.keycloak.serviceConfig.SupplementaryGroups = [ "caddy" ];

  services.postgresql = {
    ensureDatabases = [ "keycloak" ];
    ensureUsers = [
      {
        name = "keycloak";
        ensureDBOwnership = true;
      }
    ];
  };

  services.keycloak = {
    enable = true;
    database = {
      host = "/run/postgresql";
      createLocally = false;
    };
    plugins = with pkgs.keycloak.plugins; [
      junixsocket-common
      junixsocket-native-common
    ];

    settings = {
      https-port = 4338;
      hostname = "https://${domain}";
      proxy-headers = "xforwarded";
      hostname-admin = "https://${admin-domain}";
      http-enabled = false;
      # Live ACME files instead of sslCertificate/sslCertificateKey: those arm
      # the module's LoadCredential snapshot (copied into /run/keycloak/ssl at
      # unit start), so renewals never reached a running keycloak — it 502'd
      # through caddy for a month (2026-11-10 → 2026-12-12) while this dir
      # held a fresh cert. Keycloak periodically reloads https-* cert files
      # (default 1h) without a restart; direct reads need the caddy group above.
      https-certificate-file = "${certDir}/fullchain.pem";
      https-certificate-key-file = "${certDir}/key.pem";
    };
  };

  # Never race the cert dir on a fresh install: the ACME ensure unit puts a
  # self-signed pair there before the first real order completes.
  systemd.services.keycloak = {
    after = [ "acme-${domain}.service" ];
    wants = [ "acme-${domain}.service" ];
  };
}
