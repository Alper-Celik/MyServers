# OpenBao server: the fleet's runtime secret store (sops stays the root of
# trust). Loopback-only for now — the only consumer is hindsight on this
# host; other hosts get a tailnet listener when their consumers appear.
#
# First bring-up is interactive-by-design (Alper): the bootstrap unit
# initializes a single-share raft cluster once and unseals it with the
# sops-delivered key on every boot afterwards. The init JSON lands in
# /root/openbao-init.json as break-glass; once the real key is in
# MyServersSecrets that file can be removed.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  baoEnv = {
    BAO_ADDR = "http://127.0.0.1:8200";
    BAO_LISTEN = "127.0.0.1:8200";
  };
  # exit codes of `bao status`: 0 unsealed, 2 sealed or uninitialized
  bootstrapScript = pkgs.writeShellApplication {
    name = "openbao-bootstrap";
    runtimeInputs = [
      pkgs.openbao
      pkgs.jq
      pkgs.coreutils
    ];
    text = ''
      export BAO_ADDR=${baoEnv.BAO_ADDR}
      # the server needs a moment after Type=notify
      for _ in $(seq 1 12); do
        bao status -format=json >/dev/null 2>&1 && break
        sleep 5
      done

      status=$(bao status -format=json)
      if [ "$(jq -r '.initialized // empty' <<<"$status")" != "true" ]; then
        # one-time: single share, threshold 1 — key management stays with sops
        umask 077
        bao operator init -key-shares=1 -key-threshold=1 -format=json > /root/openbao-init.json
        echo "OpenBao initialized; keys written to /root/openbao-init.json — move the unseal key into MyServersSecrets"
      fi

      status=$(bao status -format=json)
      if [ "$(jq -r '.sealed // false' <<<"$status")" != "false" ]; then
        for keyfile in ${
          lib.escapeShellArg config.sops.templates."openbao-unseal-key".path
        } /root/openbao-init.json; do
          [ -f "$keyfile" ] || continue
          printf '%s' "$(head -n1 "$keyfile" | tr -d '\r\n')" | bao operator unseal - >/dev/null 2>&1 && exit 0
        done
        echo "OpenBao sealed and no unseal key worked" >&2
        exit 1
      fi
    '';
  };
in
{
  sops.secrets.OPENBAO_UNSEAL_KEY = { };
  # placeholder until first init: activation needs the key to exist, the
  # value only matters once OpenBao is initialized
  sops.templates."openbao-unseal-key" = {
    content = config.sops.placeholder.OPENBAO_UNSEAL_KEY;
    restartUnits = [ "openbao-bootstrap.service" ];
  };

  services.openbao = {
    enable = true;
    settings = {
      ui = true;
      api_addr = baoEnv.BAO_ADDR;
      listener.default = {
        type = "tcp";
        address = baoEnv.BAO_LISTEN;
        tls_disable = 1;
      };
      # storage.raft defaults to the StateDirectory (/var/lib/openbao)
    };
  };

  systemd.services.openbao-bootstrap = {
    description = "Initialize (once) and unseal OpenBao";
    wantedBy = [ "multi-user.target" ];
    requires = [ "openbao.service" ];
    after = [ "openbao.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe bootstrapScript;
    };
  };
}
