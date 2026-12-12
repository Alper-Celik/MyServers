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

  # The keycloak module feeds sslCertificate/sslCertificateKey through systemd
  # LoadCredential and copies them into /run/keycloak/ssl at unit start, so a
  # running keycloak never sees renewals: it keeps serving the cert snapshotted
  # at its last start (id.auth.how 502'd for a month, 2026-11-10 → 2026-12-12,
  # because caddy's upstream TLS verify rejected the expired snapshot while
  # /var/lib/acme/id.auth.how held a fresh cert the whole time).
  # keycloak.service defines no ExecReload, so the acme module's post-renew
  # hook (try-reload-or-restart, fired only when the cert actually changed)
  # restarts it — which re-snapshots the credentials.
  security.acme.certs.${domain}.reloadServices = [ "keycloak.service" ];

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
    sslCertificate = "${certDir}/fullchain.pem";
    sslCertificateKey = "${certDir}/key.pem";

    settings = {
      https-port = 4338;
      hostname = "https://${domain}";
      proxy-headers = "xforwarded";
      hostname-admin = "https://${admin-domain}";
      http-enabled = false;
    };

  };
}
