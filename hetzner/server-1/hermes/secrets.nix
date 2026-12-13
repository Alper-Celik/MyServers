{
  config,
  ...
}:

{
  # individual keys from inputs.MyServersSecrets secrets/hetzner/server-1.yaml
  sops.secrets = {
    OPENROUTER_API_KEY = { };
    OPENCODE_GO_API_KEY = { };
    API_SERVER_KEY = { };
    EXA_API_KEY = { };
    TELEGRAM_BOT_TOKEN_AI = { };
    GITHUB_TOKEN_AI = { };
    CONTEXT7_API_KEY = { };
    GRAFANA_SERVICE_ACCOUNT_TOKEN = { };
    FORGEJOE_AI_ACCOUNT_TOKEN = { };
  };

  # rendered into the env file the gateway reads at startup; the raw secrets
  # stay root-only, only the rendered file is owned by hermes
  sops.templates."hermes-env" = {
    content = ''
      OPENROUTER_API_KEY=${config.sops.placeholder.OPENROUTER_API_KEY}
      OPENCODE_GO_API_KEY=${config.sops.placeholder.OPENCODE_GO_API_KEY}
      API_SERVER_KEY=${config.sops.placeholder.API_SERVER_KEY}
      # Not a secret: the api_server's cors middleware 403s EVERY request that
      # carries an Origin header while API_SERVER_CORS_ORIGINS is unset —
      # `_origin_allowed` accepts only empty Origin, so any browser CORS-mode
      # fetch (browser extensions, the OpenAI JS SDK, Open WebUI behind a
      # browser) is rejected with an empty 403 before auth is even checked;
      # plain curl passes because it sends no Origin. The value parses as a
      # comma-separated origin list, and `*` is honoured in code as
      # Access-Control-Allow-Origin: * on actual requests and 200 on OPTIONS
      # preflights. `*` is acceptable here because the vhost is tailnet-only
      # (common/caddy.nix @not_local_ip guard) and every request still needs
      # the API_SERVER_KEY bearer. Known code limitation: no
      # Access-Control-Allow-Credentials is emitted on either path, which only
      # matters for cookie-credentialed clients — bearer-token SDK clients are
      # uncredentialed. (api_server.py cors_middleware / _cors_headers_for_origin.)
      API_SERVER_CORS_ORIGINS=*
      EXA_API_KEY=${config.sops.placeholder.EXA_API_KEY}
      TELEGRAM_BOT_TOKEN=${config.sops.placeholder.TELEGRAM_BOT_TOKEN_AI}
      TELEGRAM_ALLOWED_USERS=1228209533
      CONTEXT7_API_KEY=${config.sops.placeholder.CONTEXT7_API_KEY}
      FORGEJOE_AI_ACCOUNT_TOKEN=${config.sops.placeholder.FORGEJOE_AI_ACCOUNT_TOKEN}
      GRAFANA_SERVICE_ACCOUNT_TOKEN=${config.sops.placeholder.GRAFANA_SERVICE_ACCOUNT_TOKEN}
    '';
    owner = config.users.users.hermes.name;
    group = config.users.groups.hermes.name;
    restartUnits = [
      "hermes-agent.service"
    ];
  };

}
