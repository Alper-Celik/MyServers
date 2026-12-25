{
  inputs,
  pkgs,
  ...
}:
let
  # The package stamps install-stamp.json with its `version ? "0.0.0"` default
  # (no release tag reaches the nix build), and Hermes skips any plugin whose
  # manifest declares requires_hermes when the running version is older —
  # conduit's needs >=0.21.2. Take the version from the pinned source instead.
  hermesVersion =
    (builtins.fromTOML (builtins.readFile "${inputs.hermes-agent}/pyproject.toml")).project.version;
  hermes-agent = inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
    version = hermesVersion;
  };
in
{
  imports = [
    inputs.hermes-agent.nixosModules.default
    ./secrets.nix
    ./settings.nix
    ./mcp-servers.nix
    ./web.nix
    ./hindsight.nix
    ./conduit.nix
  ];

  # Fail loud if upstream's placeholder comes back: the gate would silently
  # skip the conduit plugin instead.
  services.hermes-agent.package =
    if hermesVersion == "0.0.0" then
      throw "hermes-agent pyproject.toml has the 0.0.0 placeholder; a real version is required for requires_hermes plugins"
    else
      hermes-agent;

  # The agent's shared rust compile cache. cargo runs by the hermes user wrap
  # rustc with sccache via ~/.cargo/config.toml (`build.rustc-wrapper`), so the
  # binary must exist on PATH wherever cargo does — one cold build of a
  # worktree's dependency graph then warms every other worktree and clean
  # rebuild. Declared here rather than left as a mutable `nix profile` entry.
  # A remote backend (B2 via SCCACHE_BUCKET) slots in later on the same binary.
  users.users.hermes.packages = [ pkgs.sccache ];

  # Ports shared by the agent services (settings.nix) and their caddy vhosts
  # (web.nix), declared once here and handed to both as module args.
  _module.args.hermesPorts = {
    api = 8642; # OpenAI-compatible API server (gateway platform)
    dashboard = 9119; # webapp listener (was the hermes-backend dashboard)
  };

  # SSH access for the omp coding agent on the workstation: a dedicated
  # ed25519 key whose authorized_keys entry forces the command to
  # `hermes mcp serve`, so the key can only talk to Hermes' stdio MCP server
  # (send/poll messages into conversations) — no shell, no port forwarding.
  # The omp agent uses this as its fire-and-forget offload channel and as a
  # more relaxed test surface (own user, wider sandbox than its firejail).
  # HERMES_HOME is not needed here: the hermes CLI defaults to ~/.hermes,
  # which is /var/lib/hermes/.hermes for this user — the same state the
  # gateway services use.
  users.users.hermes.openssh.authorizedKeys.keys = [
    ''command="${hermes-agent}/bin/hermes mcp serve",no-port-forwarding,no-X11-forwarding,no-agent-forwarding ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINE8Uozb7bw9NZvZrG3QcJh7TsOMJFGzGBvRSfNPty1s omp-hermes-mcp''
  ];

  # programs.nix-ld (configuration.nix) exports NIX_LD / NIX_LD_LIBRARY_PATH to
  # login sessions only — systemd units get a curated environment, and nix-ld's
  # loader panics without NIX_LD. Export them for both agent units so their
  # subprocesses (terminal tool: `uv tool install`, npm native addons, pip
  # manylinux wheels, release tarballs) can run generic binaries.
  # NOTE: MCP stdio servers do NOT inherit this — Hermes passes only
  # PATH/HOME/USER/LANG/LC_ALL/TERM/SHELL/TMPDIR/XDG_* to them, so a uvx-based
  # MCP server needs NIX_LD and NIX_LD_LIBRARY_PATH in its own `env` map.
  systemd.services = {
    hermes-agent.environment = {
      NIX_LD = "/run/current-system/sw/share/nix-ld/lib/ld.so";
      NIX_LD_LIBRARY_PATH = "/run/current-system/sw/share/nix-ld/lib";
    };
  };
}
