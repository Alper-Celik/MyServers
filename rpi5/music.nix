{
  config,
  lib,
  pkgs,
  pkgs-unstable,
  ...
}:
let
  settingsFile = (pkgs.formats.json { }).generate "navidrome.json" config.services.navidrome.settings;
in
{
  services.navidrome = {
    enable = true;
    package = pkgs-unstable.navidrome;
    # Navidrome plugins are wasi/wasm artifacts; withPlugins pulls them from the
    # package's own wasi32 cross set (the native instance refuses to evaluate them).
    withPlugins = p: [ p.audiomuseai ];
    settings = {
      Agents = "audiomuseai,lastfm,deezer,listenbrainz";
      Backup = {
        Path = "./backups";
        Schedule = "0 0 * * *";
        Count = 3;
      };
      Address = "[::1]";
      MusicFolder = "${config.services.syncthing.dataDir}/Music";
      EnableInsightsCollector = true;
    };
    environmentFile = config.sops.secrets.navidrome_secret_file.path;
  };

  # Navidrome disables a plugin whose .ndp hash changed; each nixpkgs bump
  # rebuilds the wasm. Per-plugin enable state lives only in the DB (config's
  # Plugins.Enabled just gates the system), so rescan + re-enable before
  # startup; || true keeps a broken plugin from blocking the server.
  systemd.services.navidrome.preStart = ''
    ${lib.getExe config.services.navidrome.finalPackage} --configfile ${settingsFile} plugin rescan || true
    ${lib.getExe config.services.navidrome.finalPackage} --configfile ${settingsFile} plugin enable audiomuseai || true
  '';

  services.caddy.virtualHosts."music.lab.alper-celik.dev" = {
    extraConfig = "reverse_proxy http://[::1]:${toString config.services.navidrome.settings.Port}";
  };
  systemd.services."navidrome-backup-store" = {
    serviceConfig = {
      PAMName = "sudo";
      ExecStart = "${./backups/navidrome-backup.sh}";
      Type = "oneshot";
      User = "root";
      Group = "root";
    };
    startAt = "1:*";
  };
}
