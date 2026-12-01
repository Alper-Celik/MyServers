# OpenBao server: the fleet's runtime secret store (sops stays the root of
# trust). Loopback-only for now — the first consumer is hindsight on this
# host; other hosts get a tailnet listener when their consumers appear.
#
# Bring-up is manual by design and happens exactly once, after first deploy:
# the unseal key and root token cannot be pre-generated (they are created by
# the seal at init time), so there is no bootstrap script — keys live with
# Alper, never on the host. Every host reboot re-seals and needs one manual
# `bao operator unseal`.
{
  services.openbao = {
    enable = true;
    settings = {
      ui = true;
      api_addr = "http://127.0.0.1:8200";
      listener.default = {
        type = "tcp";
        address = "127.0.0.1:8200";
        tls_disable = 1;
      };
      # storage.raft defaults to the StateDirectory (/var/lib/openbao)
    };
  };

  # a redeploy that bounced the server would leave it sealed and block every
  # consumer until the manual unseal
  systemd.services.openbao.restartIfChanged = false;
}
