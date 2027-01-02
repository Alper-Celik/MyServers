{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.keycloak;
  domain = "id.auth.how";
  admin-domain = "admin.id.auth.how";
  certDir = config.security.acme.certs.${domain}.directory;
  # Keycloakify builds two jars (KC 22-25 and all-other-versions); Keycloak 26
  # takes the latter.
  theme = inputs.keycloak-daisyui-theme.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  # keycloak-magic-link is Elastic License 2.0 (nixpkgs: unfree).
  nixpkgs.config.allowUnfreePredicate =
    pkg: builtins.elem (lib.getName pkg) [ "keycloak-magic-link" ];

  services.caddy.virtualHosts.${domain} = {
    x-expose = true;
    extraConfig = ''
      # bare domain and realm root land on the account console (the "user page").
      @main_page path / /realms/main /realms/main/
      redir @main_page https://${domain}/realms/main/account/ 302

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
    # keycloak-restrict-client-auth: per-client access restriction enforced at
    # the end of every login (required action `restrict-client-auth-enforce`,
    # auto-registered + enabled in every realm on startup) and optionally on
    # token issue. A client is restricted by adding the client role
    # `restricted-access`; nobody has access until granted it. nixpkgs carries
    # 26.1.1 (old flow-authenticator design, no required action/default-deny);
    # local copy bumps it to 26.2.0 with the hashes from NixOS/nixpkgs#596916.
    # Magic link: email magic link + passkey first-factor for the passwordless
    # main realm; Elastic License 2.0 (nixpkgs flags it unfree, allowed by name
    # above).
    # keycloak-daisyui-theme: Keycloakify login theme (daisyUI, light + OS dark),
    # built from the flake at release-latest; registered theme name is
    # `keycloak-daisyui-theme` (vite.config.ts themeName), set via realm loginTheme.
    plugins = [
      (pkgs.callPackage ../../pkgs/keycloak-restrict-client-auth.nix { })
      (pkgs.callPackage ../../pkgs/keycloak-magic-link.nix { })
      "${theme}/keycloak-theme-for-kc-all-other-versions.jar"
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
