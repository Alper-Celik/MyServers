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
      CROW_BACKEND = "podman";
      # the in-container stat probe for the socket fails here; naming it
      # explicitly short-circuits that (same env the spawned EC2 agents get)
      CROW_BACKEND_PODMAN_HOST = "unix:///run/podman/podman.sock";
      CROW_HOSTNAME = "local-0";
      CROW_HEALTHCHECK_ADDR = ":3010";
      CROW_AGENT_LABELS = "platform=linux/arm64,pool=local";
      CROW_LOG_LEVEL = "info";
      CROW_MAX_WORKFLOWS = "2";
    };
    # the socket file lives in the crow-podman user's runtime dir: pipeline
    # steps are rootless containers under that user's subuid range, not host
    # root. A file mount pins its inode - a podman-ci restart changes the
    # inode, so the agent unit is lifecycle-coupled to the service below (and
    # unit recreation on every deploy covers the boot case).
    volumes = [ "${runtimeDir}/podman/podman.sock:/run/podman/podman.sock" ];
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

  # the socket file mount pins the inode: a podman-ci restart must stop and
  # restart the agent, or the agent stares at a dead socket node.
  systemd.services.${container.serviceName} = {
    after = [ "podman-ci.service" ];
    requires = [ "podman-ci.service" ];
    partOf = [ "podman-ci.service" ];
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
