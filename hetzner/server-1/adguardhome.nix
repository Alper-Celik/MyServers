{ config, pkgs, ... }:
{
  services.adguardhome = {
    enable = true;
    allowDHCP = false;
    mutableSettings = true;
    settings = {
      http = {
        address = "[::1]:3053";
        doh.insecure_enabled = true; # tls termination by caddy handles it
      };
      dns = {
        # ratelimit_whitelist is []netip.Addr upstream — bare IPs only, so the
        # tailnet CIDRs that used to live here are a construct error and the
        # service cannot start. bind_hosts is already tailnet-only, so disable
        # rate limiting for the whole listener instead.
        ratelimit = 0;
        # Keep the key present-but-empty: yaml-merge (the preStart hook) only
        # replaces keys present in the seed, so an absent key would leave the
        # poison CIDRs in the live mutable config forever.
        ratelimit_whitelist = [ ];
        bind_hosts = [
          "100.81.156.90"
          "fd7a:115c:a1e0::8401:9c5e"
        ];
        upstream_dns = [ "[::1]:5335" ];
        refuse_any = true;
        cache_enabled = false;
        enable_dnssec = true;
        # trusted_proxies is also []netip.Addr — bare IPs, no [brackets].
        trusted_proxies = [
          "127.0.0.1"
          "::1"
        ];
      };
    };
  };

  services.unbound = {
    enable = true;
    settings = {
      server = {
        # When only using Unbound as DNS, make sure to replace 127.0.0.1 with your ip address
        # When using Unbound in combination with pi-hole or Adguard, leave 127.0.0.1, and point Adguard to 127.0.0.1:PORT
        # Bare IPv6: unbound-checkconf rejects bracketed "[::1]" ("cannot
        # parse interface") and the daemon dies with "could not open ports".
        interface = [ "::1" ];
        port = 5335;
        access-control = [ "::1 allow" ];
        # Based on recommended settings in https://docs.pi-hole.net/guides/dns/unbound/#configure-unbound
        harden-glue = true;
        harden-dnssec-stripped = true;
        use-caps-for-id = false;
        prefetch = true;
        edns-buffer-size = 1232;
        so-rcvbuf = "4m";
        num-threads = 4;
        msg-cache-size = "64m";
        rrset-cache-size = "128m";

        # Custom settings
        hide-identity = true;
        hide-version = true;
      };
    };
  };

  services.caddy.virtualHosts."adguardhome.lab.alper-celik.dev" = {
    extraConfig = ''
      reverse_proxy http://${toString config.services.adguardhome.settings.http.address}
    '';
  };
}
