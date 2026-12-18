{
  config,
  pkgs,
  crow-ci-args,
  ...
}:
let
  podmanUser = crow-ci-args.users.podman;
  runtimeDir = "/run/user/${toString podmanUser.uid}";
  container = config.virtualisation.oci-containers.containers."crow-agent-local-0";
  # See the tmpfiles rules below: the conf lives in the store and is
  # symlinked into crow-podman's home.
  #
  # Rootless pasta's --config-net copies the host interface's PRIMARY
  # IPv4/IPv6 addresses into the shared rootless-netns, so every step
  # namespace owned the host's public addresses. The forge IS this host
  # (git.auth.how A/AAAA = the host's own), so a step connecting to
  # git.auth.how hit its own address and got an instant RST (clone exit
  # 128, "Failed to connect ... after 2 ms"). --no-copy-addrs does NOT fix
  # this: it only drops the *additional* addresses and still assigns the
  # primary one. Explicit `--address` options replace them for both address
  # families (verified in a netns with pasta 2025_09: enp1s0 gets
  # 169.254.9.1 and fd00::9, none of the host's public IPs; curl -4/-6 and
  # git ls-remote to git.auth.how all succeed, v6 egress works). DNS,
  # outbound, the bridge network and --map-guest-addr are unchanged.
  configFile = pkgs.writeText "crow-podman-containers.conf" ''
    [network]
    pasta_options = ["-a", "169.254.9.1", "-a", "fd00::9"]
  '';
in
{
  virtualisation.oci-containers.containers."crow-agent-local-0" = {
    image = "codefloe.com/crowci/crow-agent:${crow-ci-args.tags.agent}";
    dependsOn = [ "crow-server" ];
    # container names resolve on the default podman network
    environment = {
      CROW_SERVER = "crow-server:9000";
      # The experimental podman backend (libpod SDK) hangs after short steps:
      # clone exits 0 and the workflow sits "running" with the agent idle
      # until the 60-min timeout (pipeline 58, 2026-12-18; stuck in
      # TailStep/WaitStep - the libpod logs/wait path). Drive the SAME
      # rootless podman service through its Docker-compatible API with the
      # mature docker backend instead; the socket mount and pasta conf stay.
      CROW_BACKEND = "docker";
      # Point at crow-podman's OWN rootless socket (${runtimeDir} on the
      # host, uid ${toString podmanUser.uid}), mounted at the same path
      # below — not Docker's /var/run/docker.sock and not a rootful/global
      # /run/podman/podman.sock. The docker backend's IsAvailable stats
      # /var/run/docker.sock unless --backend-docker-host is explicitly set,
      # which this env source does.
      CROW_BACKEND_DOCKER_HOST = "unix://${runtimeDir}/podman/podman.sock";
      # podman 6.2.1's compat API serves Docker API 1.24.0-1.44.0 while the
      # bundled moby client defaults to a newer version - pin to the max
      # supported (1.44 covers every endpoint the docker backend calls).
      CROW_BACKEND_DOCKER_API_VERSION = "1.44";
      CROW_HOSTNAME = "local-0";
      CROW_HEALTHCHECK_ADDR = ":3010";
      CROW_AGENT_LABELS = "platform=linux/arm64,pool=local";
      CROW_LOG_LEVEL = "info";
      CROW_MAX_WORKFLOWS = "2";
    };
    # the socket file lives in the crow-podman user's runtime dir: pipeline
    # steps are rootless containers under that user's subuid range, not host
    # root. Mount it at the SAME path inside the agent (not /run/podman/...)
    # so the docker backend's CROW_BACKEND_DOCKER_HOST names exactly the
    # crow-podman socket. A file mount pins its inode - a podman-ci restart
    # changes the inode, so the agent unit is lifecycle-coupled to the
    # service below (and unit recreation on every deploy covers the boot case).
    volumes = [ "${runtimeDir}/podman/podman.sock:${runtimeDir}/podman/podman.sock" ];
    # CROW_AGENT_SECRET only comes from here: a value in `environment` would be
    # passed as podman `--env`, which overrides `--env-file`
    environmentFiles = [ config.sops.templates."crow-agent-env".path ];
    labels."io.containers.autoupdate" = "registry";
  };

  sops.templates."crow-agent-env" = {
    content = ''
      CROW_AGENT_SECRET=${config.sops.placeholder.CROW_AGENT_SECRET}
    '';
    restartUnits = [ "${container.serviceName}.service" ];
  };

  # Rootless podman API service: runs as crow-podman against its own store
  # (/var/lib/crow-podman), so every step container executes without host
  # root. The service binds its own socket in the user's runtime dir - there
  # is deliberately no systemd socket unit, so nothing recreates or unlinks
  # the node behind the container's file mount. Type=notify keeps the agent's
  # After= ordering honest: the socket exists before dependents start.
  systemd.services.podman-ci = {
    description = "Rootless Podman API Service for crow ci";
    after = [ "user-runtime-dir@${toString podmanUser.uid}.service" ];
    requires = [ "user-runtime-dir@${toString podmanUser.uid}.service" ];
    wantedBy = [ "multi-user.target" ];
    # rootless podman with subuid ranges execs the setuid newuidmap/newgidmap
    # wrappers; the generated unit PATH excludes /run/wrappers/bin, so podman
    # dies with exit 125 ("newuidmap: executable file not found in $PATH").
    path = [ "/run/wrappers" ];
    serviceConfig = {
      User = podmanUser.name;
      Type = "notify";
      TimeoutStartSec = "90s";
      KillMode = "process";
      Delegate = true;
      Restart = "on-failure";
      RestartSec = "5s";
      ExecStart = "${pkgs.podman}/bin/podman system service --time=0";
      Environment = [
        "HOME=/var/lib/${podmanUser.name}"
        "XDG_RUNTIME_DIR=${runtimeDir}"
        "DBUS_SESSION_BUS_ADDRESS=unix:path=${runtimeDir}/bus"
      ];
    };
  };

  # The socket file mount pins the inode, so the agent must be restarted
  # with podman-ci. partOf propagates a systemctl stop/restart; wantedBy
  # pulls the agent back in whenever podman-ci is (re)started; the preStart
  # wait + restart policy cover the gap while podman-ci is not usable yet.
  # Do NOT hard-Require podman-ci here: its first start at boot can hang
  # until TimeoutStartSec and be auto-restarted by systemd, and a start job
  # that Requires the failed unit is cancelled (PartOf/auto-restart never
  # starts it again) — that left the pool=local agent dead after the
  # 2026-12-14 reboot at 00:18. A plain Wants keeps the start job alive:
  # after podman-ci's start job ends the preStart waits up to 300s for the
  # service to be active and the socket to exist.
  systemd.services.${container.serviceName} = {
    after = [ "podman-ci.service" ];
    wants = [ "podman-ci.service" ];
    partOf = [ "podman-ci.service" ];
    wantedBy = [ "podman-ci.service" ];
    # container exits during a podman-ci outage are expected; retry every
    # 5s until it is back instead of burning the start limit (the 100ms
    # default restart delay hits start-limit-hit within a second).
    startLimitIntervalSec = 0;
    serviceConfig.RestartSec = "5s";
    preStart = ''
      for ((i = 0; i < 300; i++)); do
        if ${config.systemd.package}/bin/systemctl is-active --quiet podman-ci.service \
          && [ -S ${runtimeDir}/podman/podman.sock ]; then
          exit 0
        fi
        sleep 1
      done
      echo "podman-ci socket ${runtimeDir}/podman/podman.sock not ready after 300s" >&2
      exit 1
    '';
  };

  # Rootless pasta's --config-net copies the host interface's primary
  # addresses into the shared rootless-netns (the podman workflow network's
  # outer namespace). The forge IS this host (git.auth.how A/AAAA = the
  # host's own), so a step connecting to git.auth.how connected to its own
  # copied address and failed instantly ("Failed to connect ... after 2 ms",
  # clone steps exit 128; every pool=local pipeline since 2026-11-24).
  # The pasta_options above give the namespace an explicit link-local
  # address instead; traffic to the forge now routes through pasta and
  # lands on the host's listeners (caddy binds *:443).
  # The conf lives in the store (configFile above), symlinked in by
  # tmpfiles: systemd read/write tmpfiles types are line-oriented (w+
  # appends, f+ truncates one line), so a multi-line INI cannot ride
  # through them, and nothing needs this file at /etc. tmpfiles runs
  # before any normal unit starts (systemd-tmpfiles-setup.service is
  # sysinit order) and NixOS switch runs tmpfiles --create during
  # activation; libpod reads containers.conf ONCE per process, so after a
  # change to configFile the rootless `podman system service` (podman-ci)
  # MUST be restarted (PartOf drags the agent down, start it again).
  systemd.tmpfiles.rules = [
    "d /var/lib/${podmanUser.name}/.config/containers 0755 ${podmanUser.name} ${podmanUser.name} - -"
    "L+ /var/lib/${podmanUser.name}/.config/containers/containers.conf - - - - ${configFile}"
  ];

  users.users.${podmanUser.name} = {
    isSystemUser = true;
    uid = podmanUser.uid;
    group = podmanUser.name;
    home = "/var/lib/${podmanUser.name}";
    createHome = true;
    linger = true;
    subUidRanges = [
      {
        startUid = 5242880;
        count = 65536;
      }
    ];
    subGidRanges = [
      {
        startGid = 5242880;
        count = 65536;
      }
    ];
  };
  users.groups.${podmanUser.name} = {
    gid = podmanUser.gid;
  };
}
