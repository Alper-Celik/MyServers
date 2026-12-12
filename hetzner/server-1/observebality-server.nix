{
  config,
  ...
}:
let
  grafana-domain = "observe.lab.alper-celik.dev";
  mimir-domain = "mimir.lab.alper-celik.dev";
  loki-domain = "loki.lab.alper-celik.dev";
  mimir-version = config.services.mimir.package.version;
in
{
  # grafana (data dashboard)
  services.postgresql = {
    enable = true;
    ensureDatabases = [ "grafana" ];
    ensureUsers = [
      {
        name = "grafana";
        ensureDBOwnership = true;
      }
    ];
  };
  services.grafana = {
    enable = true;
    settings = {
      security.secret_key = "SW2YcwTIb9zpOOhoPsMm"; # TODO: Please lets not keep it ok 🥹
      server = {
        http_addr = "127.0.0.1";
        http_port = 3080;
        enforce_domain = true;
        enable_gzip = true;
        domain = grafana-domain;
      };
      database = {
        type = "postgres";
        host = "/run/postgresql";
        user = "grafana";
      };
    };
    provision = {
      enable = true;

      datasources.settings.datasources = [
        {
          name = "Mimir";
          type = "prometheus";
          uid = "mimir";
          url = "https://${mimir-domain}/prometheus";
          jsonData = {
            httpMethod = "POST";
            prometheusType = "Mimir";
            prometheusVersion = mimir-version;
          };
        }
        {
          name = "Loki";
          type = "loki";
          uid = "loki";
          url = "https://${loki-domain}";
        }
      ];
    };

  };

  services.caddy.virtualHosts.${grafana-domain} = {
    extraConfig = "reverse_proxy http://${toString config.services.grafana.settings.server.http_addr}:${toString config.services.grafana.settings.server.http_port}";
  };

  # mimir (time series database)

  services.caddy.virtualHosts.${mimir-domain} = {
    extraConfig = ''
      header {
        X-Scope-OrgID anonymous
      }
      # deny the TSDB admin/delete API at the proxy as well
      @mimir-admin-api path /prometheus/api/v1/admin/tsdb /prometheus/api/v1/admin/tsdb/*
      respond @mimir-admin-api 403
      reverse_proxy http://[::1]:${toString config.services.mimir.configuration.server.http_listen_port}
    '';
  };

  systemd.services.mimir.serviceConfig.EnvironmentFile = config.sops.secrets.MIMIR_S3_ENV_FILE.path;
  services.mimir = {
    enable = true;
    extraFlags = [ "--config.expand-env=true" ];
    configuration = {
      target = "all";
      multitenancy_enabled = false;
      # admin_api is a GEM-only config field: OSS Mimir (3.0.8) rejects the
      # whole config at startup ("field admin_api not found in type
      # mimir.Config") and crash-loops when it is set — this took Mimir down
      # on 2026-12-01 when #37 first deployed. The OSS build has no admin API
      # to disable; #37's no-remote-deletion intent stays enforced by the
      # Caddy 403 on /prometheus/api/v1/admin/tsdb.

      server = {
        http_listen_port = 9009;
        log_level = "warn";
      };

      common.storage = {

        backend = "s3";
        s3 = {
          endpoint = "s3.eu-central-003.backblazeb2.com";
          region = "eu-central-003";
          access_key_id = "$S3_ACCESS_KEY_ID";
          secret_access_key = "$S3_SECRET_ACCESS_KEY";
        };
      };

      blocks_storage = {
        s3.bucket_name = "mimir-blocks-alper";
        bucket_store = {
          sync_dir = "/var/lib/mimir/tsdb-sync";
          index_cache = {
            backend = "inmemory";
            inmemory.max_size_bytes = 512 * 1024 * 1024;
          };
        };
        tsdb.dir = "/var/lib/mimir/tsdb";
      };
      alertmanager_storage.s3.bucket_name = "mimir-alertmanager-alper";

      ruler_storage.s3.bucket_name = "mimir-ruler-alper";

      memberlist.join_members = [ "127.0.0.1" ];

      compactor = {
        data_dir = "/var/lib/mimir/compactor";
        sharding_ring.kvstore.store = "memberlist";

      };
      # Single node ring config
      ingester.ring = {
        instance_addr = "127.0.0.1";
        kvstore.store = "memberlist";
        replication_factor = 1;
      };
      distributor.ring = {
        instance_addr = "127.0.0.1";
        kvstore.store = "memberlist";
      };

      store_gateway.sharding_ring.replication_factor = 1;

      limits = {
        out_of_order_time_window = "168h"; # a week of playback just in case my local network goes out for a week
        compactor_blocks_retention_period = 0; # infinite consider tuning it if storage costs get out of control
      };
    };
  };

  # loki (log database)
  services.caddy.virtualHosts.${loki-domain} = {
    extraConfig = ''
      header {
        X-Scope-OrgID anonymous
      }
      # deny log deletion at the proxy — belt and braces on top of
      # limits_config.deletion_mode: 403 for every remote caller even if
      # Loki's deletion config is ever flipped back
      @loki-delete-api path /loki/api/v1/delete*
      respond @loki-delete-api 403
      reverse_proxy http://[::1]:${toString config.services.loki.configuration.server.http_listen_port}
    '';
  };
  systemd.services.loki.serviceConfig.EnvironmentFile = config.sops.secrets.LOKI_S3_ENV_FILE.path;
  services.loki = {
    enable = true;
    extraFlags = [ "--config.expand-env=true" ];
    configuration = {
      auth_enabled = false;
      server = {
        http_listen_port = 3100;
        grpc_listen_port = 9096;
        log_level = "warn";
      };

      common = {
        instance_addr = "127.0.0.1";
        path_prefix = "/var/lib/loki";
        replication_factor = 1;
        ring.kvstore.store = "inmemory";
      };
      limits_config = {
        retention_period = 0; # infinite consider tuning it if storage costs get out of control
        ingestion_rate_mb = 50;
        # kill switch for the /loki/api/v1/delete API: nothing on the tailnet
        # (this vhost has no auth) may erase stored logs via the API
        deletion_mode = "disabled";
      };

      compactor = {
        working_directory = "/var/lib/loki/compactor";
        delete_request_store = "s3";
        retention_enabled = true;
      };
      schema_config = {
        configs = [
          {
            from = "2025-01-01";
            store = "tsdb";
            object_store = "s3";
            schema = "v13";
            index = {
              prefix = "loki_index_";
              period = "24h";
            };
          }
        ];
      };
      storage_config.aws = {
        endpoint = "s3.eu-central-003.backblazeb2.com";
        region = "eu-central-003";
        access_key_id = "$\{S3_ACCESS_KEY_ID\}";
        secret_access_key = "$\{S3_SECRET_ACCESS_KEY\}";
        bucketnames = "loki-alper";
      };
    };
  };
}
