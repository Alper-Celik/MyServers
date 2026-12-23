{
  config,
  lib,
  ...
}:
let
  openwebui-port = 8368;
  uid = 850;
  gid = 851;
in
{
  sops.secrets.OPENWEBUI_SECRET_KEY = {
    owner = config.users.users.openwebui.name;
    group = config.users.groups.openwebui.name;
  };
  users = {
    groups.openwebui.gid = gid;
    users.openwebui = {
      uid = uid;
      isSystemUser = true;
      group = config.users.groups.openwebui.name;
    };
  };
  virtualisation.oci-containers.containers."openwebui" = {
    image = "ghcr.io/open-webui/open-webui:main";
    user = "${toString uid}:${toString gid}";
    # loopback-only: podman DNAT bypasses the NixOS INPUT firewall, so a bare
    # port publish would be internet-reachable on this public VPS
    ports = [ "127.0.0.1:${toString openwebui-port}:8080" ];
    volumes = [
      "/var/lib/openwebui:/app/backend/data"
      "openwebui-pylibs:/opt/pylibs:U"
    ];
    environment = {
      PIP_OPTIONS = "--target=/opt/pylibs";
      PYTHONPATH = "/opt/pylibs";
      PIP_NO_CACHE_DIR = "1";
    };
    environmentFiles = [ config.sops.secrets.OPENWEBUI_SECRET_KEY.path ];
    labels."io.containers.autoupdate" = "registry";
  };
  services.caddy.virtualHosts."llm.lab.alper-celik.dev" = {
    extraConfig = "reverse_proxy http://localhost:${toString openwebui-port}";
  };
}
