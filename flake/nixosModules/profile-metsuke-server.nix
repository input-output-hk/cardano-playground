flake: {
  flake.nixosModules.profile-metsuke-server = {
    config,
    options,
    lib,
    pkgs,
    name,
    ...
  }: let
    inherit (flake.config.flake.cardano-parts.cluster.infra.aws) domain region;
    inherit (groupCfg) groupName groupFlake;
    inherit (opsLib) mkSopsSecret;

    groupOutPath = groupFlake.self.outPath;
    groupCfg = config.cardano-parts.cluster.group;
    opsLib = flake.config.flake.cardano-parts.lib.opsLib pkgs;

    # An agent refuses a plaintext upload_url that is not loopback, so the
    # operator-facing name is this nginx vhost and never the server's port.
    serverName = "metsuke-leios.${domain}";
    listenPort = 8080;

    # Loopback only and never proxied: nginx forwards all of listenPort to the
    # public, so the exposition has a port of its own that only alloy scrapes.
    metricsPort = 8081;

    metsukePackages = flake.inputs.metsuke.packages.x86_64-linux;

    # Where the builds under downloads come from, which is a separate question
    # from where the server comes from. Until the crates are tagged these are
    # the same input, so a download is rebuilt whenever anything in metsuke
    # changes; flake.nix says why a tag is better. Swap each line for the one
    # under it once those inputs are uncommented.
    #
    # clientPackages = metsukePackages;
    # fetchPackages = metsukePackages;
    clientPackages = flake.inputs.metsuke-client.packages.x86_64-linux;
    fetchPackages = flake.inputs.metsuke-fetch.packages.x86_64-linux;

    # Merge and use both the official registered pools and, as needed, a set of
    # manually curated test pools.
    table = file: (fromTOML (builtins.readFile file)).ingest.allowlist;
    generated = table ./metsuke-allowlist.toml;
    manual = table ./metsuke-allowlist-manual.toml;
    allowlist = generated // manual;

    inBoth = lib.intersectLists (builtins.attrNames generated) (builtins.attrNames manual);

    inherit (config.cardano-parts.perNode.lib) cardanoLib;
    environment = cardanoLib.environments.${groupCfg.meta.environmentName};

    # At least the agent's upload_batch_max_bytes, which is what it seals before
    # compression and what this counts after it. Set under that, a submission
    # compressing worse than the gap earns a 413, which the agent reads as
    # terminal and reseals identically, so the same body is refused until its
    # spool cap drops those rows.
    maxBodyBytes = 4194304;

    inherit (config.services.alloy) textfileCollectorDirectory;
    rosterFile = config.services.metsuke-server.roster.file;

    # A failed generator run leaves the previous roster in place, so the unit
    # state alone does not say how stale the roster has become; its mtime does.
    # On an unreadable or malformed roster the samples are omitted rather than
    # left stale, so the series goes absent.
    rosterMetrics = pkgs.writeShellApplication {
      name = "metsuke-roster-metrics";
      runtimeInputs = [pkgs.coreutils pkgs.jq];
      text = ''
        OUT=${textfileCollectorDirectory}/metsuke-roster.prom
        TMP="$OUT.tmp"
        labels='environment="${groupCfg.meta.environmentName}",group="${groupName}"'

        {
          echo "# HELP metsuke_roster_mtime_seconds When the Leios key roster file was last written."
          echo "# TYPE metsuke_roster_mtime_seconds gauge"
          echo "# HELP metsuke_roster_epoch Epoch of the tip the roster was taken at."
          echo "# TYPE metsuke_roster_epoch gauge"
          echo "# HELP metsuke_roster_slot Slot of the tip the roster was taken at."
          echo "# TYPE metsuke_roster_slot gauge"
          echo "# HELP metsuke_roster_pools Pools the roster lists a Leios key for."
          echo "# TYPE metsuke_roster_pools gauge"
          # The select emits nothing for a roster missing a field or holding
          # one of the wrong type, and -e turns that empty output into a
          # failure, so no sample is ever written without its value.
          if mtime=$(stat -c %Y ${rosterFile}) \
            && IFS=$'\t' read -r epoch slot pools < <(jq -er '
              select((.epoch | type) == "number" and (.slot | type) == "number" and (.pools | type) == "object")
              | [.epoch, .slot, (.pools | length)] | @tsv' ${rosterFile}); then
            echo "metsuke_roster_mtime_seconds{$labels} $mtime"
            echo "metsuke_roster_epoch{$labels} $epoch"
            echo "metsuke_roster_slot{$labels} $slot"
            echo "metsuke_roster_pools{$labels} $pools"
          fi
        } > "$TMP"

        mv "$TMP" "$OUT"
      '';
    };
  in {
    assertions = [
      {
        assertion = textfileCollectorDirectory != null;
        message = "${name} publishes roster metrics through the node-exporter textfile collector, so services.alloy.textfileCollectorDirectory has to be set.";
      }
      {
        assertion = allowlist != {};
        message = "flake/nixosModules/metsuke-allowlist.toml and metsuke-allowlist-manual.toml hold no pools between them, and an empty allowlist refuses every submission. Generate the first with metsuke-allowlist, as its header says.";
      }
      {
        assertion = inBoth == [];
        message = "flake/nixosModules/metsuke-allowlist.toml and metsuke-allowlist-manual.toml both name ${lib.concatStringsSep ", " inBoth}. A pool belongs to one of them.";
      }
      {
        # When off the roster is refused by the node socket and the Requisite names
        # a unit nothing defines, neither of which says why.
        assertion = config.services.cardano-node.shareNodeSocket;
        message = "${name} generates the Leios key roster, which reaches the node socket by group, so services.cardano-node.shareNodeSocket has to be on.";
      }
    ];

    sops.secrets = lib.mkMerge [
      # Root-owned rather than service-owned: systemd reads both of these as
      # root, and metsuke-server runs under DynamicUser, so no service user
      # exists to own them.
      (mkSopsSecret {
        secretName = "metsuke-aws-env";
        keyName = "${name}-metsuke-aws.env";
        inherit groupOutPath groupName name;
        fileOwner = "root";
        fileGroup = "root";
        restartUnits = [config.systemd.services.metsuke-server.name];
      })
      (mkSopsSecret {
        secretName = "metsuke-developer-password";
        keyName = "${name}-metsuke-developer-password";
        inherit groupOutPath groupName name;
        fileOwner = "root";
        fileGroup = "root";
        restartUnits = [config.systemd.services.metsuke-server.name];
      })
    ];

    services = {
      # The roster generator reaches the socket by group, which only the unit
      # this turns on makes writable.
      cardano-node.shareNodeSocket = true;
      metsuke-server = {
        enable = true;

        developerPasswordFile = config.sops.secrets.metsuke-developer-password.path;
        environmentFile = config.sops.secrets.metsuke-aws-env.path;

        # The timer that writes the Leios key roster (ADR 0011). It queries
        # this host's own node, which is why the node runs here rather than
        # being forced off.
        roster = {
          enable = true;
          package = metsukePackages.metsuke-roster;

          # Roster queries require the CLI from the Leios node release.
          cardanoCli = flake.inputs.cardano-node-leios.inputs.cardano-node-leios.packages.${pkgs.stdenv.hostPlatform.system}.cardano-cli;
          era = "dijkstra";
          network.testnetMagic = environment.peerSnapshot.NetworkMagic;

          socketPath = config.services.cardano-node.socketPath 0;
          inherit (config.services.cardano-node) socketGroup;

          # Well inside an epoch, because this is the ceiling on how long a
          # pool's key rotation takes to be accepted, and a run that fails
          # leaves the previous roster in place.
          interval = "1h";
        };

        # Field for field from contrib/server.example.toml in the metsuke repo,
        # which is where each value's reason is written down. Only the ones
        # marked below are ours to decide.
        settings = {
          listen = "127.0.0.1:${toString listenPort}";

          public_url = "https://${serverName}";

          # What this server offers for download, keyed by the name each is
          # served under, so an SPO needs no nix to get an agent. All are
          # cross-built on x86_64, so all come from that system's package set.
          # The two agents are the names the quickstart's install step links;
          # metsuke-fetch is served for a developer pulling the archive and is
          # deliberately not one of them, so it stays off that page.
          downloads = {
            metsuke-static-x86_64-linux = "${clientPackages.metsuke-static-x86_64-linux}/bin/metsuke";
            metsuke-static-aarch64-linux = "${clientPackages.metsuke-static-aarch64-linux}/bin/metsuke";
            metsuke-fetch-static-x86_64-linux = "${fetchPackages.metsuke-fetch-static-x86_64-linux}/bin/metsuke-fetch";
            metsuke-fetch-static-aarch64-linux = "${fetchPackages.metsuke-fetch-static-aarch64-linux}/bin/metsuke-fetch";
          };

          http = {
            idle_timeout_ms = 30000;
            read_timeout_ms = 60000;
            write_timeout_ms = 60000;
            # Ours: headroom for a deploy, which is when every agent uploads at
            # once. An agent sends its first submission at startup and only then
            # takes a place within upload_jitter_max_secs, so a fleet brought up
            # together arrives together that once and is spread from the next
            # interval on. A permit is taken before accept and a body is read
            # whole, so this times max_body_bytes is the ceiling on bodies held
            # in memory, and this host also runs a node.
            max_concurrent_requests = 128;
          };

          # Ours: the bucket the bootstrap workspace creates.
          archive.s3 = {
            bucket = "${flake.config.flake.cardano-parts.cluster.infra.aws.profile}-metsuke";
            inherit region;
            endpoint = "https://s3.${region}.amazonaws.com";
            request_timeout_ms = 30000;
            signature_validity_secs = 300;
            put_retries = 1;
            put_retry_backoff_ms = 500;
            list_max_pages = 1000;
          };

          ingest = {
            # Ours: generated, never hand-written.
            inherit allowlist;

            # The timer's own path, so the two cannot name different files.
            # Set this once this host's node has caught up: the server refuses
            # to start without a readable roster, and the generator writes none
            # off a node short of the tip, so setting it earlier stops cold-key
            # submissions too while nothing yet signs with a Leios key.
            leios_roster = config.services.metsuke-server.roster.file;

            max_body_bytes = maxBodyBytes;
            max_header_bytes = 4096;
            max_timestamp_skew_secs = 300;
            # Sized for the expected fleet, each agent draining its spool
            # rather than sending one submission a tick. Steady state is a
            # handful of uploads an hour each; the room above that is for the
            # burst when many drain a backlog at once.
            rate_limit_uploads = 300;
            rate_limit_uploads_total = 20000;
            rate_limit_window_secs = 3600;
          };

          developer = {
            list_max_rows = 1000;
          };

          metrics = {
            listen = "127.0.0.1:${toString metricsPort}";
            connection_timeout_ms = 2000;
            versions_per_pool = 4;
          };
        };
      };
    };

    # shareNodeSocket makes the socket group-writable from its own unit, so the
    # group alone is not enough: a run before that lands finds the socket there
    # and unwritable. Requisite rather than wants, so a tick that is too early
    # fails at once and the timer takes the next one.
    systemd = {
      services.metsuke-roster = rec {
        requisite = [
          "cardano-node.service"
          "cardano-node-socket-share.service"
        ];
        after = requisite;
      };

      services.metsuke-roster-metrics = {
        description = "Publish Leios key roster freshness for the node-exporter textfile collector";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe rosterMetrics;
          DynamicUser = true;
          # The roster is 0640 to the generator's group.
          SupplementaryGroups = ["node-textfile" "metsuke-roster"];
          ReadWritePaths = [textfileCollectorDirectory];
          ProtectSystem = "strict";
          NoNewPrivileges = true;
          PrivateTmp = true;
          TimeoutStartSec = "30s";
        };
      };

      timers.metsuke-roster-metrics = {
        wantedBy = ["timers.target"];
        timerConfig.OnCalendar = "*:0/5";
      };
    };

    services.alloy = {
      extraPrometheusRelabelNodeKeepRegex = ["^metsuke_roster_.*$"];

      # One string for the whole host, so it lives here rather than also in
      # profile-uketsuke-server, which only runs alongside this profile. acme
      # covers certificate renewal for both vhosts.
      systemdUnitInclude = "${options.services.alloy.systemdUnitInclude.default}|(^metsuke.*)|(^uketsuke.*)|(^acme-.*)";

      # Ingest counts from the server itself rather than from its journal,
      # which a Loki ingestion limit hit by any other host drops with the rest.
      extraAlloyConfig = ''
        prometheus.scrape "integrations_metsuke" {
          targets = [{
            __address__ = "${config.services.metsuke-server.settings.metrics.listen}",
            ${lib.concatStringsSep ",\n    " (lib.mapAttrsToList (n: v: "${n} = \"${v}\"") config.services.alloy.labels)},
          }]
          forward_to = [prometheus.remote_write.integrations.receiver]
          job_name = "integrations/metsuke"
          metrics_path = "/metrics"
        }
      '';
    };

    # Per-vhost request, status and latency metrics for both this server and
    # uketsuke, which share this nginx.
    services.nginx-vhost-exporter.enable = true;

    security.acme = {
      acceptTerms = true;
      defaults.email = "devops@iohk.io";
    };

    services.nginx = {
      enable = true;
      recommendedGzipSettings = true;
      recommendedOptimisation = true;
      recommendedProxySettings = true;
      recommendedTlsSettings = true;

      # metsuke-server holds one global semaphore of max_concurrent_requests
      # and takes a permit before accept, so connections past it wait in the
      # backlog. The semaphore does not know who holds a slot, and the read and
      # idle timeouts are deliberately generous for pools on bad links, so one
      # address can hold every slot for a minute at a time. Keying that on the
      # address is nginx's to do; the server states so in its own http.rs.
      appendHttpConfig = ''
        limit_conn_zone $binary_remote_addr zone=metsukeConn:10m;
        limit_req_zone $binary_remote_addr zone=metsukeSubmit:10m rate=60r/m;
        limit_conn_status 429;
        limit_req_status 429;

        # A fixed set of route names for the vts filter below; keying on $uri
        # would make every archived object path its own series.
        map $uri $metsukeRoute {
          /v1/submit submit;
          ~^/v1/(object|submissions) archive;
          ~^/files/ download;
          default other;
        }
      '';

      virtualHosts.${serverName} = {
        enableACME = true;
        forceSSL = true;

        # Well under the server's own permit count, and well over what a pool
        # needs: an agent uploads a tick's submissions one after the other on
        # one connection, and several agents behind one egress address upload on
        # a jittered hourly cadence. This is what keeps one address off those
        # permits; the request limit above is not.
        extraConfig = ''
          limit_conn metsukeConn 8;
          vhost_traffic_status_filter_by_set_key $metsukeRoute route::$server_name;
        '';

        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString listenPort}";

          # nginx's own default is 1m, the same as max_body_bytes, so a batch
          # at exactly the limit would be refused here instead of reaching the
          # server that decides it.
          extraConfig = "client_max_body_size ${toString (2 * maxBodyBytes)};";
        };

        # The rate limit is the submission path's alone. A developer sync pulls
        # one object per request as fast as the listing feeds it, so rate
        # limiting the download route would throttle the tool that reads the
        # archive.
        #
        # An agent uploads hourly but no longer once: a tick drains each stream
        # up to upload_max_submissions, so it arrives as a burst of up to 17 and
        # is then silent for an hour. The burst has to clear a whole tick, and
        # several agents behind one egress address at that. What keeps one
        # address off the server's slots is limit_conn below, not this.
        locations."/v1/submit" = {
          proxyPass = "http://127.0.0.1:${toString listenPort}";

          extraConfig = ''
            client_max_body_size ${toString (2 * maxBodyBytes)};
            limit_req zone=metsukeSubmit burst=64 nodelay;
          '';
        };
      };
    };

    networking.firewall.allowedTCPPorts = [
      config.services.nginx.defaultHTTPListenPort
      config.services.nginx.defaultSSLListenPort
    ];
  };
}
