# Fleet-wide Keycloak realm declarations. Every host declares the clients its
# services need; the host running Keycloak merges them into the realm files
# keycloak-config-cli reconciles. Client bodies are raw Keycloak client
# representations (realm-export format); Keycloak validates them on apply.
{ lib, ... }:
{
  options.services.x-kc-realm.realms = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          clients = lib.mkOption {
            type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
            default = { };
          };
          # Raw realm-level Keycloak fields (e.g. registrationAllowed, ssoSessionMaxLifespan).
          settings = lib.mkOption {
            type = lib.types.attrsOf lib.types.anything;
            default = { };
          };
        };
      }
    );
    default = { };
    description = ''
      Keycloak realms as keycloak-config-cli input, keyed by realm name.
      Declarations from every host are merged on the Keycloak host; identical
      client keys across hosts merge field by field, list values are replaced.
    '';
  };
}
