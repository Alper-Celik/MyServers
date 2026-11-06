{
  lib,
  hermesPorts,
  ...
}:

{
  services.caddy.virtualHosts = {
    "hermes.lab.alper-celik.dev" = {
      extraConfig = lib.mkMerge [
        # Public trigger path for the GitHub /ac_agent webhook.
        #
        # common/caddy.nix blocks every request whose client IP is outside the
        # tailnet with a 403 (@not_local_ip, emitted at mkOrder 400). GitHub's
        # delivery IPs are obviously not on the tailnet, so this ONE path is
        # exempted — mkOrder 100 lands it before that guard; `caddy adapt` on the
        # generated Caddyfile confirms the path matcher precedes the
        # static_response 403 in the site's handler chain.
        #
        # Exposure: the path is HMAC-SHA256 authenticated by the hermes webhook
        # adapter (per-route secret in webhook_subscriptions.json) AND the route's
        # script re-checks the comment author against an allow-list, so an
        # unsigned or non-allow-listed POST runs nothing. Everything else on this
        # vhost — the Webapp (gateway's browser-hosted Desktop) — stays
        # tailnet-only, and the adapter itself listens on loopback
        # (platforms.webhook.extra.host in settings.nix).
        (lib.mkOrder 100 ''
          @github_ac_agent path /webhooks/github-ac-agent*
          handle @github_ac_agent {
            reverse_proxy 127.0.0.1:8644
          }
        '')
        # Public trigger path for the Forgejo agent pipeline (git.auth.how →
        # hermes). One ACCOUNT-scoped webhook on Alper's Forgejo user covers all
        # his repos — no per-repo hooks, no admin-token handoff.
        #
        # The hermes webhook adapter validates GitHub/GitLab/Svix/Linear HMAC
        # headers but not Forgejo's X-Gitea-Signature. Forgejo's signature is
        # algorithmically IDENTICAL to the Linear one it does validate (hex
        # HMAC-SHA256 of the raw body with the route secret), so caddy only has
        # to copy it under the name the adapter checks — and the adapter's name
        # for it is the bare "Linear-Signature" (Linear's own webhook header,
        # no X- prefix; gateway/platforms/webhook.py reads
        # headers["linear-signature"]). The adapter then does the real
        # cryptographic verification, exactly as for GitHub. An unsigned or
        # forged delivery has no valid signature; the adapter answers the same
        # 404 as an unknown route so route names cannot be enumerated, and
        # caddy adds no trust of its own. (Verified with `caddy adapt`: this
        # renders as headers.request.set, a request-header placeholder copy —
        # no plugin, no extra service.)
        (lib.mkOrder 100 ''
          @forgejo_ac_agent path /webhooks/forgejo-ac-agent*
          handle @forgejo_ac_agent {
            reverse_proxy 127.0.0.1:8644 {
              header_up Linear-Signature "{http.request.header.X-Gitea-Signature}"
            }
          }
        '')
        "reverse_proxy http://localhost:${toString hermesPorts.dashboard}"
      ];
    };
    "hermes-api.lab.alper-celik.dev" = {
      extraConfig = "reverse_proxy http://localhost:${toString hermesPorts.api}";
    };
  };
}
