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
    loginTheme = "keycloak-daisyui-theme";
    emailTheme = "keycloak";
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
  # Passwordless: passkey (loginless WebAuthn) or email magic link, which also
  # creates the account on an unknown address (mail-only sign up; no password
  # field anywhere, registration form disabled).
  services.x-kc-realm.realms.main.settings = {
    enabled = true;
    registrationAllowed = false;
    resetPasswordAllowed = false;
    rememberMe = false;
    loginTheme = "keycloak-daisyui-theme";
    emailTheme = "keycloak";
    browserFlow = "main-passwordless";
    # New users come from the magic link with just an email; don't ask them to
    # complete a profile (default profile requires firstName/lastName, which
    # makes Keycloak attach the VERIFY_PROFILE action to every new user).
    requiredActions = [
      {
        alias = "VERIFY_PROFILE";
        name = "Verify Profile";
        providerId = "VERIFY_PROFILE";
        enabled = false;
        defaultAction = false;
      }
    ];
    authenticationFlows = [
      {
        alias = "main-passwordless";
        description = "Passwordless: passkey or email magic link";
        providerId = "basic-flow";
        topLevel = true;
        builtIn = false;
        authenticationExecutions = [
          {
            authenticator = "auth-cookie";
            requirement = "ALTERNATIVE";
            priority = 10;
            userSetupAllowed = false;
            authenticatorFlow = false;
          }
          {
            authenticator = "webauthn-authenticator-passwordless";
            requirement = "ALTERNATIVE";
            priority = 20;
            userSetupAllowed = false;
            authenticatorFlow = false;
          }
          {
            authenticatorFlow = true;
            requirement = "ALTERNATIVE";
            priority = 30;
            flowAlias = "main-email";
            userSetupAllowed = false;
          }
        ];
      }
      {
        alias = "main-email";
        description = "Magic link email sign-in / sign-up";
        providerId = "basic-flow";
        topLevel = false;
        builtIn = false;
        authenticationExecutions = [
          {
            authenticator = "ext-magic-form";
            authenticatorConfig = "main-magic-link";
            requirement = "REQUIRED";
            priority = 10;
            userSetupAllowed = false;
            authenticatorFlow = false;
          }
        ];
      }
    ];
    authenticatorConfig = [
      {
        alias = "main-magic-link";
        config = {
          # unknown email -> create the account (username = email)
          "ext-magic-create-nonexistent-user" = "true";
          "ext-magic-update-profile-action" = "false";
          "ext-magic-update-password-action" = "false";
          # redeeming the link proves mailbox ownership: mark email verified
          # and drop anything an unverified account had
          "ext-magic-reset-credentials-on-verify" = "true";
        };
      }
    ];
  };

  sops.templates."keycloak-realm-env" = {
    content = ''
      KEYCLOAK_URL=https://admin.id.auth.how
      KEYCLOAK_USER=adminuser
      KEYCLOAK_PASSWORD=${config.sops.placeholder.KEYCLOAK_ADMIN_PASSWORD}
      IMPORT_FILES_LOCATIONS=${realmDir}/*.json
      IMPORT_VALIDATE=true
      IMPORT_VAR_SUBSTITUTION_ENABLED=true
      # remote-state tracking on: kccli prunes only what the realm files
      # previously declared (removing a client from Nix still deletes it),
      # while clients added by hand in the admin console survive.
      IMPORT_REMOTE_STATE_ENABLED=true
      # flows are not covered by remote state: declare-and-prune applies, so
      # keep non-built-in flows that are not listed in the realm files
      IMPORT_MANAGED_AUTHENTICATION_FLOW=no-delete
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
    wants = [
      "keycloak.service"
      "tailscaled.service"
    ];
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [ realmDir ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      EnvironmentFile = config.sops.templates."keycloak-realm-env".path;
      TimeoutStartSec = 300;
      # A switch can restart keycloak.service and keycloak-realm.service in
      # the same transaction; the restart ordering still lets this unit start
      # while Keycloak is down (Caddy answers 502 for admin.id.auth.how).
      # Wait for Keycloak to answer before importing.
      ExecStartPre = pkgs.writeShellScript "wait-for-keycloak" ''
        set -eu
        for _ in $(seq 1 60); do
          if ${lib.getExe pkgs.curl} -fsS --max-time 3 "$KEYCLOAK_URL/realms/master" >/dev/null 2>&1; then
            exit 0
          fi
          sleep 2
        done
        echo "keycloak not ready at $KEYCLOAK_URL after 120s" >&2
        exit 1
      '';
      # kccli is idempotent: retry a few times in case Keycloak blips mid-import.
      ExecStart = pkgs.writeShellScript "keycloak-realm-import" ''
        set -u
        for attempt in 1 2 3; do
          ${lib.getExe pkgs.keycloak-config-cli} && exit 0
          echo "keycloak-config-cli failed (attempt $attempt), retrying in 5s" >&2
          sleep 5
        done
        exit 1
      '';
    };
  };
}
