# OpenBao server: the fleet's runtime secret store. sops stays the root of
# trust — the static seal key is an ordinary sops secret, so OpenBao unseals
# itself from the rendered key file at every boot: no bootstrap script, no
# manual unseal, no external KMS dependency. Tailnet-only exposure via caddy.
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
      # raft path must point at the unit's StateDirectory; without an explicit
      # storage block bao refuses to boot ("a storage backend must be
      # specified") — the module has no storage default
      storage.raft = {
        path = "/var/lib/openbao";
        node_id = "ovhcloud-server-1";
      };
      # the rendered file is 0400 root-owned and the unit runs as a
      # DynamicUser, so the daemon reads the key through systemd's
      # LoadCredential mount instead of the raw path; key id and key must
      # change together (previous_key/previous_key_id carry rotation)
      seal.static = {
        current_key_id = "ovhcloud-1";
        current_key = "file:///run/credentials/openbao.service/seal-key";
      };
      listener.default = {
        type = "tcp";
        address = "127.0.0.1:8200";
        tls_disable = 1;
      };
    };
  };

  # root reads the sops-rendered key file and hands it to the unit as a
  # read-only credential; a redeploy that bounced the server would only
  # re-render the key file and re-seal-and-auto-unseal, never seal forever
  systemd.services.openbao.serviceConfig.LoadCredential =
    "seal-key:/run/secrets/rendered/openbao-seal-key";

  # tailnet-only by convention (x-expose defaults to false: 403 for anything
  # outside private ranges and the tailnet CGNAT range); the ACME cert comes
  # from the shared Cloudflare DNS-01 setup, so fleet hosts get valid TLS.
  services.caddy.virtualHosts."bao.lab.alper-celik.dev" = {
    extraConfig = "reverse_proxy http://127.0.0.1:8200";
  };
}
