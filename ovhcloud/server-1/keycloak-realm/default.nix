# Realm definitions reconciled into Keycloak at activation by keycloak-config-cli.
{
  all-configs,
  config,
  lib,
  pkgs,
  ...
}:
let
  mkClient = name: client: { clientId = name; } // client;
  # Validate the rendered realm against keycloak-config-cli's own import schema at
  # build time: a misspelled client field fails the build instead of silently
  # being ignored by Keycloak on apply.
  mkRealmFile =
    name: realm:
    let
      raw = pkgs.writeText "keycloak-realm-${name}.json" (
        builtins.toJSON (
          realm.settings
          // {
            realm = name;
          }
          // lib.optionalAttrs (realm.clients != { }) {
            clients = lib.mapAttrsToList mkClient realm.clients;
          }
        )
      );
    in
    pkgs.runCommand "keycloak-realm-${name}.json" { nativeBuildInputs = [ pkgs.check-jsonschema ]; } ''
      check-jsonschema --schemafile ${pkgs.keycloak-config-cli.src}/src/main/resources/keycloak-config-cli-import-schema.json ${raw}
      cp ${raw} $out
    '';

  # Clients are declared on the host that uses them; merge every host's
  # declarations (all-configs includes this host).
  realms = lib.foldl' lib.recursiveUpdate { } (
    lib.mapAttrsToList (_: host: host.config.services.x-kc-realm.realms) all-configs
  );
  realmFiles = lib.mapAttrs' (
    name: realm: lib.nameValuePair "${name}.json" (mkRealmFile name realm)
  ) realms;
  realmDir = pkgs.linkFarm "keycloak-realms" (
    lib.mapAttrsToList (name: path: {
      inherit name path;
    }) realmFiles
  );
in
{
  sops.secrets.KEYCLOAK_ADMIN_PASSWORD = { };
  sops.secrets.KEYCLOAK_PRIVATE_GITHUB_CLIENT_SECRET = { };

  # Realm-level settings (brokering, signup limitations). Realm fields left out
  # here are untouched by keycloak-config-cli.
  services.x-kc-realm.realms.private.settings = {
    registrationAllowed = false;
    resetPasswordAllowed = false;
    rememberMe = false;
    identityProviders = [
      {
        alias = "github";
        providerId = "github";
        enabled = true;
        firstBrokerLoginFlowAlias = "first broker login";
        config = {
          clientId = "Ov23liIrzqeHDurflNIJ";
          # read from the sops-rendered file by kccli var substitution
          clientSecret = "$(file:UTF-8:${config.sops.secrets.KEYCLOAK_PRIVATE_GITHUB_CLIENT_SECRET.path})";
          defaultScope = "user:email";
        };
      }
    ];
  };

  # New realm created ahead of the consolidation; nothing points at it yet
  # (clients and the GitHub IdP stay in `private` until the switch).
  services.x-kc-realm.realms.main.settings = {
    enabled = true;
  };

  sops.templates."keycloak-realm-env" = {
    content = ''
      KEYCLOAK_URL=https://admin.id.auth.how
      KEYCLOAK_USER=adminuser
      KEYCLOAK_PASSWORD=${config.sops.placeholder.KEYCLOAK_ADMIN_PASSWORD}
      IMPORT_FILES_LOCATIONS=${realmDir}/*.json
      IMPORT_VALIDATE=true
      IMPORT_VAR_SUBSTITUTION_ENABLED=true
      # realm file is authoritative for the types it declares: undeclared
      # non-default clients and identity providers are deleted
      IMPORT_REMOTE_STATE_ENABLED=false
    '';
    restartUnits = [ "keycloak-realm.service" ];
  };

  systemd.services.keycloak-realm = lib.mkIf (realms != { }) {
    description = "Reconcile Keycloak realms with keycloak-config-cli";
    # admin.id.auth.how is the admin vhost (id.auth.how only exposes the public
    # OIDC paths) and resolves to the host's tailnet address.
    after = [
      "keycloak.service"
      "tailscaled.service"
    ];
    wants = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [ realmDir ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      EnvironmentFile = config.sops.templates."keycloak-realm-env".path;
      ExecStart = lib.getExe pkgs.keycloak-config-cli;
    };
  };
}
