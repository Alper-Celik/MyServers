{
  lib,
  pkgs,
  config,
  ...
}:
let
  cfg = config.services.forgejo;
  srv = cfg.settings.server;
in
{
  services.caddy.virtualHosts."git.alper-celik.dev" = {
    x-expose = true;
    extraConfig = "redir https://${cfg.settings.server.DOMAIN}{uri} permanent";
  };

  services.caddy.virtualHosts.${cfg.settings.server.DOMAIN} = {
    x-expose = true;
    extraConfig = "reverse_proxy http://localhost:${toString srv.HTTP_PORT}";
  };

  services.forgejo = {
    enable = true;
    database.type = "postgres";

    lfs.enable = true;

    settings = {
      server = {
        DOMAIN = "git.auth.how";
        ROOT_URL = "https://${srv.DOMAIN}/";
        HTTP_PORT = 3030;
      };
      service.DISABLE_REGISTRATION = true;
      # Forgejo 15 reclassified CGNAT (100.64.0.0/10) as private, which blocks
      # webhook deliveries to Tailscale MagicDNS names — hermes.lab resolves to
      # the host's tailnet IP (100.81.156.90), so the agent-trigger webhook to
      # https://hermes.lab.alper-celik.dev/webhooks/forgejo-ac-agent failed with
      # "webhook can only call allowed HTTP servers" (ALLOWED_HOST_LIST=external
      # only). Name ONE host explicitly — hostname patterns are matched before
      # the IP rules — instead of opening up the tailnet range or loopback.
      webhook = {
        ALLOWED_HOST_LIST = "external,hermes.lab.alper-celik.dev";
      };
    };
  };

  services.openssh.settings.AcceptEnv = [ "GIT_PROTOCOL" ];
}
