# OpenBao server: the fleet's runtime secret store. sops stays the root of
# trust — the static seal key is an ordinary sops secret, so OpenBao unseals
# itself from the rendered key file at every boot: no bootstrap script, no
# manual unseal, no external KMS dependency. Loopback-only for now; tailnet
# listeners come when remote consumers appear.
{
  config,
  ...
}:
{
  sops.secrets.OPENBAO_SEAL_KEY = { };
  sops.templates."openbao-seal-key" = {
    content = config.sops.placeholder.OPENBAO_SEAL_KEY;
  };

  services.openbao = {
    enable = true;
    settings = {
      ui = true;
      api_addr = "http://127.0.0.1:8200";
      # the file holds the hex-form 32-byte key; key id and key must change
      # together (previous_key/previous_key_id carry rotation)
      seal.static = {
        current_key_id = "ovhcloud-1";
        current_key = "file:///run/secrets/rendered/openbao-seal-key";
      };
      listener.default = {
        type = "tcp";
        address = "127.0.0.1:8200";
        tls_disable = 1;
      };
      # storage.raft defaults to the StateDirectory (/var/lib/openbao)
    };
  };

  # tailnet-only by convention (x-expose defaults to false: 403 for anything
  # outside private ranges and the tailnet CGNAT range); the ACME cert comes
  # from the shared Cloudflare DNS-01 setup, so fleet hosts get valid TLS.
  services.caddy.virtualHosts."bao.lab.alper-celik.dev" = {
    extraConfig = "reverse_proxy http://127.0.0.1:8200";
  };

  # a redeploy that bounced the server would leave it sealed and block every
  # consumer until the seal key file is reachable again
  systemd.services.openbao.restartIfChanged = false;
}
