# Conduit push notifications: the `conduit` platform plugin from the pinned
# cogwheel0/conduit-hermes-push mirror. Subscriptions are managed by the
# Conduit app over the API server; nothing else is configured here.
{
  inputs,
  pkgs,
  ...
}:
let
  # extraPlugins names the link after lib.getName, and the input's store path is
  # called `-source`; re-name it so the link reads nix-managed-conduit-hermes-push.
  plugin = pkgs.runCommandLocal "conduit-hermes-push" { } ''
    cp -r ${inputs.conduit-hermes-push}/. $out
  '';
in
{
  services.hermes-agent.extraPlugins = [ plugin ];
}
