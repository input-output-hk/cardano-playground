flake @ {
  inputs,
  config,
  lib,
  self,
  moduleWithSystem,
  withSystem,
  ...
}: let
  inherit (config.flake) nixosModules nixosConfigurations;
  inherit (config.flake.cardano-parts.cluster.infra.aws) domain;
in
  with builtins;
  with lib; {
    flake.colmena = let
      # Region defs:
      # Frankfurt, Germany
      eu-central-1.aws.region = "eu-central-1"; # a
      # Ireland
      eu-west-1.aws.region = "eu-west-1"; # b
      # Ohio, USA
      us-east-2.aws.region = "us-east-2"; # c
      # Stockholm, Sweden
      eu-north-1.aws.region = "eu-north-1"; # d
      # Sydney, Australia
      ap-southeast-2.aws.region = "ap-southeast-2"; # e
      # Sao Paulo, Brazil
      sa-east-1.aws.region = "sa-east-1"; # f
      # Cape Town, Africa
      af-south-1.aws.region = "af-south-1"; # g
      # Tokyo, Japan
      ap-northeast-1.aws.region = "ap-northeast-1"; # h
      # California, USA
      us-west-1.aws.region = "us-west-1"; # i
      # Oregon, USA
      us-west-2.aws.region = "us-west-2"; # j

      # Instance defs:
      # c5a-large.aws.instance.instance_type = "c5a.large";
      # c5ad-large.aws.instance.instance_type = "c5ad.large";
      c5d-2xlarge.aws.instance.instance_type = "c5d.2xlarge";
      # c6id-large.aws.instance.instance_type = "c6id.large";
      # c6id-xlarge.aws.instance.instance_type = "c6id.xlarge";
      c6id-2xlarge.aws.instance.instance_type = "c6id.2xlarge";
      # c6i-12xlarge.aws.instance.instance_type = "c6i.12xlarge";
      # c8id-large.aws.instance.instance_type = "c8id.large";
      c8id-xlarge.aws.instance.instance_type = "c8id.xlarge";
      c8id-2xlarge.aws.instance.instance_type = "c8id.2xlarge";
      # i7ie-2xlarge.aws.instance.instance_type = "i7ie.2xlarge";
      # m5a-large.aws.instance.instance_type = "m5a.large";
      # m5ad-large.aws.instance.instance_type = "m5ad.large";
      m5ad-xlarge.aws.instance.instance_type = "m5ad.xlarge";
      # m6id-xlarge.aws.instance.instance_type = "m6id.xlarge";
      m8id-xlarge.aws.instance.instance_type = "m8id.xlarge";
      # m8id-2xlarge.aws.instance.instance_type = "m8id.2xlarge";
      # m5a-2xlarge.aws.instance.instance_type = "m5a.2xlarge";
      r5-xlarge.aws.instance.instance_type = "r5.xlarge";
      r5-2xlarge.aws.instance.instance_type = "r5.2xlarge";
      # r5d-4xlarge.aws.instance.instance_type = "r5d.4xlarge";
      r6a-large.aws.instance.instance_type = "r6a.large";
      r6a-xlarge.aws.instance.instance_type = "r6a.xlarge";
      r8id-xlarge.aws.instance.instance_type = "r8id.xlarge";
      # t3a-micro.aws.instance.instance_type = "t3a.micro";
      # t3a-small.aws.instance.instance_type = "t3a.small";
      t3-medium.aws.instance.instance_type = "t3.medium";
      t3a-medium.aws.instance.instance_type = "t3a.medium";
      t3a-large.aws.instance.instance_type = "t3a.large";
      # t3a-xlarge.aws.instance.instance_type = "t3a.xlarge";

      # Helper fns:
      # # Preview rebuild helpers. Enable these before the first replacement.
      az = suffix: {config, ...}: {
        aws.instance.availability_zone = "${config.aws.region}${suffix}";
      };

      previewZfs = {config, ...}: {
        imports = [amiZfs eZfs];
        services.cardano-node = {
          immutableDatabasePath = config.services.cardano-node.databasePath 0;
          volatileDatabasePath = "/ephemeral/cardano-node/${config.services.cardano-node.dbPrefix 0}";
        };
      };

      previewLsm = lsmPath "/ephemeral/cardano-node/lsm/";

      # Add each cross-region peer as it enters the inventory.
      previewMesh = peers: eRel (filter (peer: hasAttr peer nixosConfigurations) peers);

      ebs = size: {aws.instance.root_block_device.volume_size = mkDefault size;};
      # ebsIops = iops: {aws.instance.root_block_device.iops = mkDefault iops;};
      # ebsTp = tp: {aws.instance.root_block_device.throughput = mkDefault tp;};
      # ebsHighPerf = recursiveUpdate (ebsIops 10000) (ebsTp 1000);

      # Helper defs:
      disableAlertCount.cardano-parts.perNode.meta.enableAlertCount = false;

      # leios.imm.db is rewritten constantly, so each snapshot pins close to a
      # full copy of it. Measured across the fleet on 2026-09-26, each snapshot
      # holds 2.0G to 3.6G, so the module default of 72 projects to 147G to
      # 259G of snapshots per host. 36 snapshots at the 20 minute cadence is a
      # 12h window and roughly half that.
      # The cadence stays at 20 minutes because leios-chain-snapshot cuts its
      # immutable chain from the newest autosnap.
      leiosSnapRetention.services.zfs-snapshots.keep = 36;
      # delete.aws.instance.count = 0;

      # Cardano group assignments:
      group = name: {
        # Apply group wide common imports
        imports =
          optionals (hasPrefix "dijkstra" name) [node-dijkstra amiZfs]
          ++ optionals (hasPrefix "leios" name) [amiZfs leiosLogging inputs.cardano-parts.nixosModules.profile-zfs-snapshots leiosSnapRetention]
          ++ optionals (hasPrefix "preview" name) [hiConn leiosTcp]
          ++ optionals (hasPrefix "preprod" name) [hiConn]
          ++ optionals (hasPrefix "sanchonet" name) [node-sanchonet noBPerf]
          ++ optionals (hasPrefix "mainnet" name) [];

        cardano-parts.cluster.group = config.flake.cardano-parts.cluster.groups.${name};

        # Since all machines are assigned a group, this is a good place to include default aws instance tags
        aws.instance.tags =
          {
            # This group environment name will override the
            # flake.cluster.infra.generic environment name for aws instances.
            environment = config.flake.cardano-parts.cluster.groups.${name}.meta.environmentName;
            group = name;
          }
          // optionalAttrs (hasPrefix "leios" name) {
            costCenter = "\${var.tag_costCenterLeios}";
          };
      };

      # Cardano-node modules for group deployment
      #deadnix: skip
      node = {
        imports = [
          # Base cardano-node and tracer service
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-node-service
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-tracer-service
          # Config for cardano-node group deployments
          inputs.cardano-parts.nixosModules.profile-cardano-node-group
          inputs.cardano-parts.nixosModules.profile-cardano-custom-metrics
          bperfNoPublish
        ];
      };

      node-pre = {
        imports = [
          # Base cardano-node service
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-node-service-ng
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-tracer-service-ng

          # Config for cardano-node group deployments
          inputs.cardano-parts.nixosModules.profile-cardano-node-group
          inputs.cardano-parts.nixosModules.profile-cardano-custom-metrics
          bperfNoPublish

          pre
        ];
      };

      # node-pre-mem-opt = mkCustomNodePre "cardano-node-11-2-0-memOpt";
      # node-pre-11-2-x = mkCustomNodePre "cardano-node-11-2-x";

      node-leios = mkLeiosNode (mkCustomNodePre "cardano-node-leios.inputs.cardano-node-leios");

      mkLeiosNode = base: {config, ...}:
        base
        // {
          # Preserve the selected node service and package imports.
          imports = base.imports ++ [nixosModules.leios-mempool-monitor];

          environment.systemPackages = [
            (withSystem "x86_64-linux" ({inputs', ...}: inputs'.cardano-node-leios.packages.mempool-monitor-static))
          ];

          # Each leios partition now follows the node's own db paths, so
          # leios.imm.db sits beside immutable/ and leios.vol.db beside
          # volatile/. Keep the growing immutable partition on the ebs root and
          # put the write heavy volatile partition on the instance store. Note
          # ledger/ and gsm/ follow the volatile path too.
          services.cardano-node = {
            immutableDatabasePath = config.services.cardano-node.databasePath 0;
            volatileDatabasePath = "/ephemeral/cardano-node/${config.services.cardano-node.dbPrefix 0}";

            # Let internal nodes bootstrap and recover when fewer than three
            # big ledger peers are available for GenesisMode.
            extraNodeConfig.ConsensusMode = "PraosMode";
          };

          systemd.services.cardano-node = {
            # Dropped for w38a: the db is now split into leios.imm.db and
            # leios.vol.db under the node's own db paths, so the single Filepath
            # this read no longer exists. The repair also predates w38a and is
            # likely stale, so it is parked rather than ported.
            #
            # path = with pkgs; [sqlite];
            # preStart = lib.mkForce '''
            #   # Make it a bit more likely for sync to work.
            #   # https://github.com/input-output-hk/ouroboros-leios/issues/998
            #   DB=<leios db path>
            #
            #   # The node creates this db on first start, so on a fresh machine neither the
            #   # file nor the tables exist yet.  A bare sqlite3 call on a missing path exits 1
            #   # and leaves a 0 byte file behind, so check the file before probing the schema.
            #   # ebsMissingTxs is w35 and later, so a w34 db fails the count and is skipped
            #   # rather than half repaired.
            #   if [ -s "$DB" ] \
            #     && [ "$(sqlite3 -readonly "$DB" \
            #          "SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('ebs','ebTxs','ebsMissingTxs');")" = 3 ]; then
            #     # No foreign keys are declared, so nothing cascades.  Both child tables
            #     # have to be cleared before ebs, since they select from it.
            #     sqlite3 "$DB" "
            #       DELETE FROM ebsMissingTxs WHERE ebHashBytes IN (SELECT ebHashBytes FROM ebs WHERE 0 <= missingTxCount);
            #       DELETE FROM ebTxs WHERE ebHashBytes IN (SELECT ebHashBytes FROM ebs WHERE 0 <= missingTxCount);
            #       DELETE FROM ebs WHERE 0 <= missingTxCount;
            #     "
            #   fi
            # ''';

            # Disable periodic recycling to observe whether recent builds still
            # leak memory until OOM. Keep normal restart-on-failure behavior.
            serviceConfig = {
              RuntimeMaxSec = "infinity";
              RuntimeRandomizedExtraSec = 0;
            };
          };
        };

      # One in-memory relay runs the stock 11.3 RC from cardano-parts.
      node-leios-11-3 = {config, ...}: {
        imports = [(mkLeiosNode node-pre) ccfg];

        # Override the group's forced config only here. Stock 11.3 lacks the
        # prototype's egress and adaptive endorsement options and uses the
        # v4 spelling for transaction submission V2.
        services.cardano-node.nodeConfig = mkOverride 40 (
          removeAttrs config.cardano-parts.perNode.lib.cardanoLib.environments.leios.nodeConfig [
            "EgressBudgetMbps"
            "LeiosAdaptiveEndorsements"
            "TxSubmissionLogicVersion"
          ]
          // {
            MinNodeVersion = "11.3.0";
            TxSubmissionLogic.V2 = {};
          }
        );
      };

      # Leios next-release override
      # node-leios-ng = {
      #   imports = [
      #     node-leios
      #     {
      #       cardano-parts.perNode.pkgs = let
      #         next = inputs.cardano-node-leios-ng.inputs.cardano-node-leios.packages.x86_64-linux;
      #       in {
      #         cardano-cli = lib.mkOverride 40 next.cardano-cli;
      #         cardano-node = lib.mkOverride 40 next.cardano-node;
      #         cardano-submit-api = lib.mkOverride 40 next.cardano-submit-api;
      #         cardano-tracer = lib.mkOverride 40 next.cardano-tracer;
      #       };
      #     }

      #     # rc-2026w48 is built from consensus main (leios-main-compat), not
      #     # leios-prototype. The leios env in cardanoLibNg is shared with the
      #     # w47 prototype hosts, so only the w48 deltas from upstream's musashi
      #     # config are applied here; everything else, including the Forwarder
      #     # backend and the LeiosKernel/LeiosPeer Debug traces, is inherited:
      #     # https://github.com/input-output-hk/ouroboros-leios/commit/c09a664b5
      #     #
      #     # Drop this once the leios env config in iohk-nix moves to w48.
      #     (nixos: {
      #       services.cardano-node = {
      #         # Removing keys needs the group's mkForce'd nodeConfig
      #         # overridden, as extraNodeConfig can only add.
      #         nodeConfig = let
      #           inherit (nixos.config.cardano-parts.perNode.lib) cardanoLib;
      #           inherit (nixos.config.cardano-parts.cluster.group.meta) environmentName;
      #           base = cardanoLib.environments.${environmentName}.nodeConfig;
      #           leiosTracers = ["Consensus.LeiosKernel" "Consensus.LeiosPeer" "LeiosFetch.Remote" "LeiosNotify.Remote"];
      #         in
      #           mkOverride 40 (
      #             # Ignored by w48: the LeiosDB is always SQLite and there is
      #             # no offer lead limit.
      #             removeAttrs base ["LeiosDbConfig" "LeiosMinOfferLead"]
      #             // {
      #               # Drop the prototype's unlimited maxFrequency on the leios
      #               # tracers and its LeiosNotify message silences.
      #               TraceOptions =
      #                 removeAttrs base.TraceOptions [
      #                   "LeiosNotify.Remote.Receive.RequestNext"
      #                   "LeiosNotify.Remote.Receive.Votes"
      #                   "LeiosNotify.Remote.Send.RequestNext"
      #                   "LeiosNotify.Remote.Send.Votes"
      #                 ]
      #                 // genAttrs leiosTracers (n: removeAttrs base.TraceOptions.${n} ["maxFrequency"]);
      #             }
      #           );

      #         extraNodeConfig.TraceOptions = {
      #           "ChainDB.AddBlockEvent.AddedToCurrentChain".detail = "DDetailed";
      #           "ChainDB.AddBlockEvent.SwitchedToAFork".detail = "DDetailed";
      #           "LeiosFetch.Remote".severity = "Notice";
      #           "LeiosNotify.Remote".severity = "Notice";
      #         };
      #       };
      #     })
      #   ];
      # };

      # SanchoNet peers on 11.2.4 and 11.3.0 encode perasSupport differently in
      # N2N v16. Use v15 until the remaining 11.2.4 peers have upgraded.
      node-sanchonet.services.cardano-node.extraNodeConfig.ExperimentalProtocolsEnabled = false;

      node-dijkstra = {
        services.cardano-node = {
          configFormat = "enveloped";
          extraNodeConfig = {
            # While the general network config is genesis mode, maintain
            # internal stability with praos as 3 big ledger peers are
            # configured required for genesis syncing, so if our own pool
            # groups go down, genesis mode may become problematic for our own
            # recovery.
            ConsensusMode = "PraosMode";
            # TraceOptions = {
            #   "ChainDB.AddBlockEvent.AddBlockValidation" = {
            #     "severity" = "Debug";
            #     "detail" = "DDetailed";
            #   };

            #   "ChainDB.AddBlockEvent" = {
            #     "severity" = "Debug";
            #     "detail" = "DDetailed";
            #   };
            # };
          };
        };
      };

      # Opt in per host to capture both IPE eventlogs and ghc-debug snapshots.
      # Only the selected diagnostic relays import this profile.
      # node-leios-ghc-debug = {
      #   imports = [node-leios nixosModules.profile-leios-heap-debug];
      # };

      eRel = relList: {
        imports = [
          inputs.cardano-parts.nixosModules.profile-cardano-node-topology
          {
            services.cardano-node-topology = {
              role = mkDefault "edge";
              extraNodeListProducers =
                map (name: {
                  inherit name;
                  trustable = true;
                  addressType = "fqdn";
                })
                relList;
            };
          }
        ];
      };

      leiosBp = bp;

      # An off cluster peer carried as a trusted localRoot alongside whatever
      # the role already produces to. extraProducers rather than the
      # extraNodeListProducers eRel uses, because that one resolves colmena
      # machine names and this address belongs to no machine here. The port is
      # the peer's own rather than this cluster's, so it stays a literal.
      #
      # Imported per host, not folded into leiosBp, since leiosRedTeamBp
      # imports leiosBp and the red team is not meant to hold this peer.
      leiosTrustedPeer = {
        imports = [
          inputs.cardano-parts.nixosModules.profile-cardano-node-topology
          {
            services.cardano-node-topology.extraProducers = [
              {
                address = "144.76.1.222";
                port = 3001;
                trustable = true;
              }
            ];
          }
        ];
      };

      leiosRedTeamBp = {
        config,
        pkgs,
        ...
      }: let
        inherit (config.cardano-parts.perNode.meta) cardanoNodePort;
        inherit (config.cardano-parts.perNode.lib) cardanoLib;
        inherit (config.cardano-parts.cluster) group;
        environment = cardanoLib.environments.${group.meta.environmentName};
        opsLib = flake.config.flake.cardano-parts.lib.opsLib pkgs;
      in {
        imports = [
          leiosBp

          topoEdge
          # Just importing topoEdge leads to a conflict due to topoBp being imported by leiosBp.
          {services.cardano-node-topology.role = mkForce "edge";}

          nixosModules.leios-piranha
        ];

        cardano-parts.perNode.meta.enableDns = mkForce true;

        sops.secrets = opsLib.mkSopsSecret rec {
          groupOutPath = group.groupFlake.self.outPath;
          inherit (group) groupName;
          inherit name;
          pathPrefix = "${groupOutPath}/secrets/";
          secretName = "nix-access-tokens";
          keyName = "nix-access-tokens.conf";
          fileOwner = "root";
          fileGroup = "root";
        };

        nix.extraOptions = ''
          !include ${config.sops.secrets.nix-access-tokens.path}
        '';

        security.acme = {
          acceptTerms = true;
          defaults.email = "devops@iohk.io";
        };

        networking.firewall.allowedTCPPorts = [
          cardanoNodePort
          config.services.nginx.defaultHTTPListenPort
          config.services.nginx.defaultSSLListenPort
        ];

        services = {
          cardano-node = {
            useLedgerAfterSlot = mkForce environment.useLedgerAfterSlot;
            extraNodeConfig.PeerSharing = true;
          };

          cardano-leios-piranha = {
            enable = true;
            openFirewall = true;
            netClusterIps = [
              "157.180.99.170"
              "2a01:4f9:3090:3026::2"
            ];
            netClusterPort = 9100;
          };

          # Red-team machines must not ban peers during adversarial testing.
          fail2ban.enable = mkForce false;
        };
      };

      leiosRel = {
        imports = [rel cardanoNodeFail2ban];

        # Tmp access during fire load test
        aws.instance.sshIngress = true;
        programs.auth-keys-hub.github.users = ["ch1bo"];
      };

      cardanoNodeFail2ban = nixos: {
        # NixOS tracks jail settings but not custom filters for activation.
        # Reload on filter changes so the running jails use the deployed regex.
        systemd.services.fail2ban.reloadTriggers =
          map
          (jail: nixos.config.environment.etc."fail2ban/filter.d/${jail}.conf".source)
          ["cnode-burst" "cnode-flood"];

        # IncludeConnection carries explicit Inbound/Outbound provenance;
        # HandshakeSuccess and the local port do not distinguish direction.
        services.cardano-node.extraNodeConfig.TraceOptions.
          "Net.ConnectionManager.Remote.IncludeConnection".severity = "Debug";

        services.fail2ban.jails = let
          inboundFilter = {
            Init.journalmatch = "_SYSTEMD_UNIT=cardano-node.service";
            # Leios logs JSON (addr or address). Preview also uses human-readable
            # journal lines. Fail2ban prefixes the message with host and process.
            # Indent the second regex as an INI continuation.
            Definition.failregex = concatStringsSep "\n            " [
              ''"ns"\s*:\s*"Net\.ConnectionManager\.Remote\.IncludeConnection"(?=.*"provenance"\s*:\s*"Inbound").*"remoteAddress"\s*:\s*\{\s*"addr(?:ess)?"\s*:\s*"<HOST>"''
              ''^\s*(?:(?:[\w.-]+ )?cardano-node(?:-start)?(?:\[\d+\])?: )?(?:\[[^]\r\n]*\])?\[[\w.-]+:Net\.ConnectionManager\.Remote\.IncludeConnection\]\(Debug,\d+\)\s+TrIncludeConnection Inbound <HOST>:\d+\s*$''
            ];
          };
          inboundSettings = {
            # The node's UID logs land in user-*.journal, excluded by
            # SYSTEM_ONLY. Keep the node-unit journalmatch while reading both.
            backend = "systemd[journalflags=0]";
            port = nixos.config.cardano-parts.perNode.meta.cardanoNodePort;
            bantime = 3600;
          };
        in {
          # Sustained inbound reconnects: 300 accepts in ten minutes.
          cnode-flood = {
            filter = inboundFilter;
            settings =
              inboundSettings
              // {
                findtime = 600;
                maxretry = 300;
              };
          };
          # Short bursts: 30 accepts in 30 seconds. Separate jail names give
          # independent firewall chains so expiry in one cannot undo the other.
          cnode-burst = {
            filter = inboundFilter;
            settings =
              inboundSettings
              // {
                findtime = 30;
                maxretry = 30;
              };
          };
        };
      };

      metsukeServer.imports = [
        inputs.metsuke.nixosModules.metsuke-server
        inputs.cardano-parts.nixosModules.module-nginx-vhost-exporter
        nixosModules.profile-metsuke-server
      ];

      # Reads the roster metsukeServer's timer writes, so only on a host with it.
      uketsukeServer.imports = [
        inputs.uketsuke.nixosModules.uketsuke
        inputs.cardano-parts.nixosModules.module-nginx-vhost-exporter
        nixosModules.profile-uketsuke-server
      ];

      # dmq-node on Mithril's pre-release-preview DMQ network, beside the
      # host's cardano-node. Network values are from the pre-release-preview
      # row of Mithril's networks matrix; the relay/bp split follows Mithril's
      # "production" signer deployment.
      dmqPreviewPort = 6161;
      dmqPreviewRelays = ["preview1-test-a-1" "preview1-test-a-2"];
      dmqLocalRoot = {
        advertise,
        trustable,
      }: accessPoints: {
        inherit accessPoints advertise trustable;
        valency = length accessPoints;
      };
      dmqPreviewPeers = hosts:
        dmqLocalRoot {
          advertise = false;
          trustable = true;
        } (map (host: {
            address = "${host}.${domain}";
            port = dmqPreviewPort;
          })
          hosts);
      # Loopback only: alloy is the sole reader. cardano-node takes 12798 and,
      # with a second instance, 12799.
      dmqMetricsPort = 12800;
      dmqPreview = {
        config,
        options,
        ...
      }: {
        imports = [inputs.dmq-node.nixosModules.dmq-node];
        services = {
          alloy = {
            systemdUnitInclude = "${options.services.alloy.systemdUnitInclude.default}|(^dmq-node.*)";
            extraAlloyConfig = ''
              prometheus.scrape "integrations_dmq_node" {
                targets = [{
                  __address__ = "127.0.0.1:${toString dmqMetricsPort}",
                  ${concatStringsSep ",\n    " (mapAttrsToList (n: v: "${n} = \"${v}\"") config.services.alloy.labels)},
                }]
                forward_to = [prometheus.remote_write.integrations.receiver]
                job_name = "integrations/dmq-node"
                metrics_path = "/metrics"
              }
            '';
          };
          # The node socket is 0755 by default; dmq-node connects through the
          # cardano-node group, which needs write permission on the socket.
          cardano-node.shareNodeSocket = true;
          dmq-node = {
            enable = true;
            networkMagic = 2147483650;
            port = dmqPreviewPort;
            cardanoNodeConfig = config.services.cardano-node.nodeConfig;
            cardanoNodeSocketPath = config.services.cardano-node.socketPath 0;
            cardanoNodeSocketGroup = config.services.cardano-node.socketGroup;
            hostAddr = "0.0.0.0";
            topology = {
              publicRoots = [];
              useLedgerAfterSlot = -1;
            };
            extraSettings.PeerSelectionCounters = true;
            traceOptions."" = {
              backends = ["Stdout MachineFormat" "PrometheusSimple suffix 127.0.0.1 ${toString dmqMetricsPort}"];
              severity = "Info";
            };
          };
        };
      };

      # Public dmq relay: Mithril's bootstrap peers plus the other playground
      # dmq relays.
      dmqPreviewRelay = {name, ...}: {
        imports = [dmqPreview];
        services.dmq-node = {
          openFirewall = true;
          topology.localRoots = [
            (dmqLocalRoot {
                advertise = true;
                trustable = false;
              } (map (port: {
                address = "34.76.22.193";
                inherit port;
              }) [6161 11002]))
            (dmqPreviewPeers (remove name dmqPreviewRelays))
          ];
          extraSettings.PeerSharing = true;
        };
      };

      # Block producer dmq-node: dials only the playground dmq relays, accepts
      # no inbound peers, and is what the host's mithril-signer publishes its
      # signatures to.
      dmqPreviewBp = {config, ...}: {
        imports = [dmqPreview];
        services.dmq-node = {
          topology.localRoots = [(dmqPreviewPeers dmqPreviewRelays)];
          extraSettings.PeerSharing = false;
        };
        # The signer derives the DMQ magic from its NETWORK, and falls back to
        # the aggregator when publishing to DMQ fails.
        systemd.services.mithril-signer = {
          environment.DMQ_NODE_SOCKET_PATH = config.services.dmq-node.socketPath;
          serviceConfig.SupplementaryGroups = [config.services.dmq-node.group];
        };
      };

      metsukeAgent.imports = [
        inputs.metsuke.nixosModules.metsuke
        nixosModules.profile-metsuke-agent
      ];

      # Scheduled load across Centrifuge and three firehoses, 12 TPS each (48 TPS total).
      leiosLoadEnabled = true;

      leiosCentrifuge.imports = [
        nixosModules.cardano-tx-centrifuge
        {
          imports = optional leiosLoadEnabled nixosModules.profile-leios-tx-centrifuge;
          services.cardano-tx-centrifuge = {
            # Two hours on, two hours off, aligned with all firehoses in UTC.
            continuous = false;
            startOnCalendar = "00/4:00:00 UTC";
            stopOnCalendar = "02/4:00:00 UTC";
            maxRuntimeSeconds = 7800; # Two-hour window plus a ten-minute backstop.
            settings = {
              rate_limit.params.tps = 12;
              # observers.local-follower.params.confirmation_depth = 3;
              workloads.synthetic-chain.targets = {
                leios1-rel-a-1 = {
                  addr = "leios1-rel-a-1.play.dev.cardano.org";
                  port = 3001;
                };

                leios2-rel-b-1 = {
                  addr = "leios2-rel-b-1.play.dev.cardano.org";
                  port = 3001;
                };

                leios3-rel-c-1 = {
                  addr = "leios3-rel-c-1.play.dev.cardano.org";
                  port = 3001;
                };
              };
            };
          };
        }
        (eRel ["leios1-rel-a-1" "leios2-rel-b-1" "leios3-rel-c-1"])
      ];

      # Scheduled load, aligned with centrifuge. Add to any host
      # already running a node, one instance per host, and fund
      # secrets/groups/<group>/deploy/<host>-firehose-fund.skey first, because
      # tx-firehose exits when the startup UTxO query comes back empty.
      leiosFirehose.imports = [
        nixosModules.cardano-tx-firehose
        {
          imports = optional leiosLoadEnabled nixosModules.profile-leios-tx-firehose;
          services.cardano-tx-firehose.tps = 12;
        }
      ];

      leiosFilesNginx.imports = [
        nixosModules.leios-files-nginx
        ({config, ...}: let
          immPath = config.services.cardano-node.immutableDatabasePath 0;
        in {
          services.leios-files-nginx = {
            acmeEmail = "devops@iohk.io";

            # Follow wherever the node actually keeps its immutable partition
            # rather than the module default, and drop to a live read when that
            # is off the pool. Without this, immOnEphemeral would leave the
            # artifact job looking for a snapshot of a path that no longer sits
            # on the dataset, which it reports and then exits 0 on, so the host
            # would quietly stop publishing.
            chainSnapshot = {
              sourcePath = immPath;
              sourceOnZfs = !hasPrefix "/ephemeral/" immPath;
            };
          };
        })
      ];

      # For a host resyncing from genesis: keep serving nothing rather than
      # publishing a truncated chain. Drop once it has a complete artifact set.
      # Unused at present; leios1-rel-a-1 finished its resync 2026-09-22.
      # leiosNoPublish = {services.leios-files-nginx.chainSnapshot.enable = false;};

      # mkCustomNode = flakeInput: let
      #   input = getAttrFromPath (splitString "." flakeInput) inputs;
      # in {
      #   imports = [
      #     node
      #     {
      #       cardano-parts.perNode = {
      #         pkgs = {
      #           cardano-cli = mkForce input.packages.x86_64-linux.cardano-cli;
      #           cardano-node = mkForce input.packages.x86_64-linux.cardano-node;
      #           cardano-submit-api = mkForce input.packages.x86_64-linux.cardano-submit-api;
      #         };
      #       };
      #     }
      #   ];
      # };

      mkCustomNodePre = flakeInput: let
        input = getAttrFromPath (splitString "." flakeInput) inputs;
      in {
        imports = [
          node-pre
          {
            cardano-parts.perNode = {
              pkgs = {
                cardano-cli = mkForce input.packages.x86_64-linux.cardano-cli;
                cardano-node = mkForce input.packages.x86_64-linux.cardano-node;
                cardano-submit-api = mkForce input.packages.x86_64-linux.cardano-submit-api;
                cardano-tracer = mkForce input.packages.x86_64-linux.cardano-tracer;
              };
            };
          }
        ];
      };

      submit-api = {
        imports = [
          # The service module config default is cardanoLib submitApiConfig, so
          # no explicit config override is required here.
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-submit-api-service-ng
          inputs.cardano-parts.nixosModules.profile-cardano-submit-api
        ];
      };

      ccMon = {imports = [inputs.cardano-parts.nixosModules.profile-cardano-committee-monitor];};

      # Big ledger peer reachability census; one host per environment
      census = {imports = [inputs.cardano-parts.nixosModules.profile-cardano-census];};

      # Include blockPerf by default with no upstream push to CF -- only push prom metrics
      bperfNoPublish = {
        imports = [
          inputs.cardano-parts.nixosModules.profile-blockperf
          {
            services.blockperf = {
              publish = false;
              useSopsSecrets = false;
            };
          }
        ];
      };

      # Mithril signing config
      mithrilRelay = {imports = [inputs.cardano-parts.nixosModules.profile-mithril-relay];};
      declMRel = node: {services.mithril-signer.relayEndpoint = nixosConfigurations.${node}.config.ips.privateIpv4 or "ip-module not available";};
      declMSigner = node: {services.mithril-relay.signerIp = nixosConfigurations.${node}.config.ips.privateIpv4 or "ip-module not available";};

      # Profiles
      pre = {imports = [inputs.cardano-parts.nixosModules.profile-pre-release];};

      openFwTcp = port: {networking.firewall.allowedTCPPorts = [port];};

      # Applied after the default RTS arguments; override only the allocation area.
      nodeAllocation32m.services.cardano-node.rts_flags_override = ["-A32m"];

      nodeRamPct = ramPercent: nixos: {services.cardano-node.totalMaxHeapSizeMiB = nixos.nodeResources.memMiB * ramPercent / 100;};

      # Add inhibitNode to a host's imports before restoring state. The marker
      # must be absent until the restore is complete. Then create it and start
      # the units manually, or remove inhibitNode and redeploy.
      inhibitNode = {config, ...}: let
        guard.unitConfig.ConditionPathExists = "/state/ephemeral-restore-complete";
        instances = config.services.cardano-node.instances;
        nodeUnits =
          ["cardano-node"]
          ++ optionals (instances > 1) (genList (i: "cardano-node-${toString i}") instances);
        ephemeral = config.services.aws.ec2.ephemeral;
        snapshots = ephemeral.zfs.snapshots;
      in {
        systemd = mkMerge [
          {services = genAttrs nodeUnits (_: guard);}
          # blockPerf exhausts its retries waiting for node.json during a restore.
          (mkIf (config.services.blockperf.enable or false) {services.blockPerf = guard;})
          (mkIf (ephemeral.fsType == "zfs" && snapshots.enable) {
            services.${snapshots.serviceName} = guard;
            timers.${snapshots.serviceName} = guard;
          })
        ];
      };

      # Historically, this parameter could result in up to 4 times the specified amount of ram being consumed.
      # However, this doesn't seem to be the case anymore.
      varnishRamPct = ramPercent: nixos: {services.cardano-webserver.varnishRamAvailableMiB = nixos.nodeResources.memMiB * ramPercent / 100;};

      ram8gib = nixos: {
        # On an 8 GiB machine, 7.5 GiB is reported as available in free -h; 74%
        services.cardano-node.totalMaxHeapSizeMiB = 5734;
        systemd.services.cardano-node.serviceConfig.MemoryMax = nixos.lib.mkForce "7G";
      };

      # ram4gib = nixos: {
      #   # On an 4 GiB machine, 3.5 GiB is reported as available in free -h; 74%
      #   services.cardano-node.totalMaxHeapSizeMiB = 2652;
      #   systemd.services.cardano-node.serviceConfig.MemoryMax = nixos.lib.mkForce "3G";
      # };

      # An lsm-tree session dir must be empty or an already existing session, so
      # any node which keeps other state in the same dir needs its own subdir.
      lsmPath = path: {
        services.cardano-node = {
          lsmDatabasePath = path;
          withUtxoHdLsmt = true;
        };
      };

      # Move the immutable partition onto the instance store, so leios.imm.db
      # lands there rather than on the ebs root. node-leios keeps it on ebs on
      # the assumption that it is cold and append mostly, which the leios
      # sqlite db beside it is not: it is 9G, read randomly in 4k pages, and on
      # ebs those reads amplify against the 128k zfs recordsize and serialise
      # at about 1ms each, which is what blocks the serving path. The instance
      # store is ext2, so no recordsize amplification, and has no ebs
      # throughput ceiling.
      #
      # This points the immutable path at the same directory the volatile path
      # already uses. The two sets of names do not collide: immutable/ and
      # leios.imm.db alongside volatile/, leios.vol.db, ledger/ and gsm/.
      #
      # The instance store does not survive a stop/start, so a host using this
      # has to be resynced or restored from an artifact after one. Move the
      # existing immutable/, leios.imm.db* , lock and protocolMagicId across
      # with the node stopped, before deploying this.
      # immOnEphemeral = {config, ...}: {
      #   services.cardano-node.immutableDatabasePath =
      #     mkForce "/ephemeral/cardano-node/${config.services.cardano-node.dbPrefix 0}";
      # };

      lsm = lsmPath "/ephemeral/cardano-node/";

      smash = {
        imports = [
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-smash-service
          inputs.cardano-parts.nixosModules.profile-cardano-smash
          {services.cardano-smash.acmeEmail = "devops@iohk.io";}
        ];
      };

      # Snapshots: add this to a dbsync machine defn and deploy; remove once the snapshot is restored.
      # Snapshots for mainnet can be found at: https://update-cardano-mainnet.iohk.io/cardano-db-sync/index.html
      # snapshot = {services.cardano-db-sync.restoreSnapshot = "$SNAPSHOT_URL";};

      webserver = {
        imports = [
          inputs.cardano-parts.nixosModules.profile-cardano-webserver
          {
            services.cardano-webserver = {
              acmeEmail = "devops@iohk.io";

              # Always keep the book staging alias present so we aren't making frequent ACME cert requests
              # when temporarily publishing a staging environment and then removing it shortly later.
              serverAliases = ["book-staging.${domain}"];
            };
          }
        ];
      };

      # Topology profiles
      # Note: not including a topology profile will default to edge topology if module profile-cardano-node-group is imported
      topoBp = {imports = [inputs.cardano-parts.nixosModules.profile-cardano-node-topology {services.cardano-node-topology = {role = "bp";};}];};
      topoRel = {imports = [inputs.cardano-parts.nixosModules.profile-cardano-node-topology {services.cardano-node-topology = {role = "relay";};}];};
      topoEdge = {imports = [inputs.cardano-parts.nixosModules.profile-cardano-node-topology {services.cardano-node-topology = {role = "edge";};}];};

      # The new default snapshot interval that will be used starting with node 11.1.0 is 40 * k.
      # This snippet sets the same thing on node 11.0.1.
      # "snap40k" = {
      #   imports = [
      #     (nixos: let
      #       inherit (nixos.config.cardano-parts.cluster.group.meta) environmentName;
      #       inherit (nixos.config.cardano-parts.perNode.lib) cardanoLib;
      #       inherit (cardanoLib.environments.${environmentName}.nodeConfig) ShelleyGenesisFile;
      #       k = (fromJSON (readFile ShelleyGenesisFile)).securityParam;
      #     in {
      #       services.cardano-node.extraNodeConfig.LedgerDB.SnapshotInterval = 40 * k;
      #     })
      #   ];
      # };

      # Roles
      bp = {
        imports = [
          inputs.cardano-parts.nixosModules.role-block-producer
          topoBp
          {
            # Disable machine DNS creation for block producers to avoid ip discovery
            cardano-parts.perNode.meta.enableDns = false;
          }
        ];
      };

      rel = {name, ...}: {
        imports =
          [inputs.cardano-parts.nixosModules.role-relay topoRel]
          ++ optional (hasPrefix "preview" name) cardanoNodeFail2ban;
      };

      # deadnix: skip
      dbsync = {
        imports = [
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-node-service
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-tracer-service
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-db-sync-service
          inputs.cardano-parts.nixosModules.profile-cardano-db-sync
          inputs.cardano-parts.nixosModules.profile-cardano-node-group
          inputs.cardano-parts.nixosModules.profile-cardano-custom-metrics
          inputs.cardano-parts.nixosModules.profile-cardano-postgres
          {
            services.cardano-node.shareNodeSocket = true;
            services.cardano-postgres.enablePsqlrc = true;
          }
          bperfNoPublish
        ];
      };

      dbsync-pre = {
        imports = [
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-node-service-ng
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-tracer-service-ng
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-db-sync-service-ng
          inputs.cardano-parts.nixosModules.profile-cardano-db-sync
          inputs.cardano-parts.nixosModules.profile-cardano-node-group
          inputs.cardano-parts.nixosModules.profile-cardano-custom-metrics
          inputs.cardano-parts.nixosModules.profile-cardano-postgres
          {
            # cardano-parts.perNode = {
            #   lib.cardanoLib = config.flake.cardano-parts.pkgs.special.cardanoLibCustom inputs.iohk-nix-custom "x86_64-linux";
            #   pkgs = {inherit (inputs.cardano-node-custom.packages.x86_64-linux) cardano-cli cardano-node cardano-submit-api;};
            # };
            services.cardano-node.shareNodeSocket = true;
            services.cardano-postgres.enablePsqlrc = true;
          }

          pre
          bperfNoPublish
        ];
      };

      dbsync-leios = {
        imports = [
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-db-sync-service
          inputs.cardano-parts.nixosModules.profile-cardano-db-sync
          inputs.cardano-parts.nixosModules.profile-cardano-node-group
          inputs.cardano-parts.nixosModules.profile-cardano-custom-metrics
          inputs.cardano-parts.nixosModules.profile-cardano-postgres
          (nixos: {
            services.cardano-node.shareNodeSocket = true;
            services.cardano-postgres.enablePsqlrc = true;

            cardano-parts.perNode = {
              pkgs = {
                inherit (inputs.cardano-node-leios.inputs.cardano-node-leios.packages.x86_64-linux) cardano-cli cardano-node;
                cardano-db-sync = mkForce inputs.cardano-db-sync-leios.packages.x86_64-linux."cardano-db-sync:exe:cardano-db-sync";
                cardano-db-tool = mkForce inputs.cardano-db-sync-leios.packages.x86_64-linux."cardano-db-tool:exe:cardano-db-tool";
                cardano-db-sync-pkgs = mkForce {
                  inherit (nixos.config.cardano-parts.perNode.lib) cardanoLib;
                  cardanoDbSyncHaskellPackages.cardano-db-tool.components.exes.cardano-db-tool = nixos.config.cardano-parts.perNode.pkgs.cardano-db-tool;
                  # This pin remains the same and doesn't need to be updated
                  schema = "${inputs.cardano-db-sync-leios}/schema";
                };
              };
            };
          })
          (eRel ["leios1-rel-a-1" "leios2-rel-b-1" "leios3-rel-c-1"])
        ];
      };

      dbsync-dijkstra = {
        imports = [
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-node-service-ng
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-tracer-service-ng
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-db-sync-service
          inputs.cardano-parts.nixosModules.profile-cardano-db-sync
          inputs.cardano-parts.nixosModules.profile-cardano-node-group
          inputs.cardano-parts.nixosModules.profile-cardano-custom-metrics
          inputs.cardano-parts.nixosModules.profile-cardano-postgres
          (nixos: {
            services.cardano-node.shareNodeSocket = true;
            services.cardano-postgres.enablePsqlrc = true;

            cardano-parts.perNode = {
              pkgs = {
                cardano-db-sync = mkForce inputs.cardano-db-sync-dijkstra.packages.x86_64-linux."cardano-db-sync:exe:cardano-db-sync";
                cardano-db-tool = mkForce inputs.cardano-db-sync-dijkstra.packages.x86_64-linux."cardano-db-tool:exe:cardano-db-tool";
                cardano-db-sync-pkgs = mkForce {
                  inherit (nixos.config.cardano-parts.perNode.lib) cardanoLib;
                  cardanoDbSyncHaskellPackages.cardano-db-tool.components.exes.cardano-db-tool = nixos.config.cardano-parts.perNode.pkgs.cardano-db-tool;
                  # This pin remains the same and doesn't need to be updated
                  schema = "${inputs.cardano-db-sync-dijkstra}/schema";
                };
              };
            };
          })
          (eRel ["dijkstra1-rel-a-1" "dijkstra2-rel-b-1" "dijkstra3-rel-c-1"])
          pre
        ];
      };
      # ogmios = {
      #   imports = [
      #     config.flake.cardano-parts.cluster.groups.default.meta.cardano-ogmios-service
      #     nixosModules.ogmios
      #   ];
      # };

      # pparamsApi = {
      #   imports = [
      #     nixosModules.profile-cardano-node-pparams-api
      #     {
      #       services = {
      #         cardano-node.shareNodeSocket = true;
      #         cardano-node-pparams-api = {
      #           acmeEmail = "devops@iohk.io";
      #         };
      #       };
      #     }
      #   ];
      # };

      mithrilRelease = {imports = [nixosModules.mithril-release-pin];};
      mithrilSignerDisable = {services.mithril-signer.enable = false;};
      mithrilSignerStack = {systemd.services.mithril-signer.environment.RUST_MIN_STACK = "33554432";};

      # Skip tx inputs whose source tx is missing instead of aborting.
      # Only in the leios db-sync fork.
      # dbsyncDoomsday = {systemd.services.cardano-db-sync.environment.EXTRA_DB_SYNC_ARGS = "--doomsday";};

      dbsyncPub = {
        pkgs,
        config,
        name,
        ...
      }: {
        # Override profile-cardano-postgres defaults to enable public access
        services.postgresql = {
          enableTCPIP = mkForce true;

          authentication = mkForce ''
            local   all all ident        map=explorer-users
            host    all all 127.0.0.1/32 scram-sha-256
            host    all all ::1/128      scram-sha-256
            hostssl all all all          scram-sha-256
          '';

          # Create a tmp user manually after the system has been nixos activated:
          # sudo -iu postgres -- psql
          #   create user <USER> login password '<PASSWORD>';
          #   grant pg_read_all_data to <USER>;
          #
          # Access:
          # psql "host=$HOST port=$PORT user=$USER dbname=$DB sslmode=require"
          settings = {
            password_encryption = "scram-sha-256";
            ssl = "on";
            ssl_ca_file = "server.crt";
            ssl_cert_file = "server.crt";
            ssl_key_file = "server.key";
          };
        };

        system.activationScripts.pgSelfSignedCert.text = ''
          PG_MAJOR="${head (splitString "." config.services.postgresql.package.version)}"
          TARGET="/var/lib/postgresql/$PG_MAJOR"

          if [ -d "$TARGET" ]; then
            cd "$TARGET"

            if ! [ -s server.key ]; then
              echo "Creating a new postgresl self-signed cert on ${name}..."

              set -x
              rm -f server.*
              ${pkgs.openssl}/bin/openssl req \
                -new \
                -x509 \
                -days 3650 \
                -nodes \
                -subj "/C=DE/O=IOG/OU=SRE/CN=${name}.${domain}" \
                -keyout server.key \
                -out server.crt

              chmod 0400 server.key
              chown postgres:postgres server*
              set +x
            else
              echo "A postgresql self-signed cert exists on ${name}."
            fi
          fi
        '';
      };

      dijkstraSmash = {services.cardano-smash.serverAliases = ["dijkstra-smash.${domain}"];};
      mainnetSmash = {services.cardano-smash.serverAliases = ["mainnet-smash.${domain}"];};
      mainnet2Smash = {services.cardano-smash.serverAliases = ["mainnet2-smash.${domain}"];};
      preprodSmash = {services.cardano-smash.serverAliases = flatten (map (e: ["${e}.${domain}" "${e}.world.dev.cardano.org"]) ["preprod-smash" "preprod-explorer"]);};
      previewSmash = {services.cardano-smash.serverAliases = flatten (map (e: ["${e}.${domain}" "${e}.world.dev.cardano.org"]) ["preview-smash" "preview-explorer"]);};
      sanchonetSmash = {services.cardano-smash.serverAliases = ["sanchonet-smash.${domain}"];};

      faucet = {
        imports = [
          # TODO: Module import fixup for local services
          # config.flake.cardano-parts.cluster.groups.default.meta.cardano-faucet-service
          inputs.cardano-parts.nixosModules.service-cardano-faucet

          inputs.cardano-parts.nixosModules.profile-cardano-faucet
          {services.cardano-faucet.acmeEmail = "devops@iohk.io";}
          {services.cardano-node.shareNodeSocket = true;}
        ];
      };

      faucetReleasePin = moduleWithSystem ({system}: _: {
        imports = [
          {cardano-parts.perNode.pkgs.cardano-faucet = withSystem system ({config, ...}: mkForce config.cardano-parts.pkgs.cardano-faucet);}
        ];
      });

      faucetNginxPolicy = {
        config,
        pkgs,
        name,
        ...
      }: let
        inherit (config.cardano-parts.cluster) group;
        opsLib = flake.config.flake.cardano-parts.lib.opsLib pkgs;
        policy = "cardano-faucet-nginx-policy.conf";
      in {
        # keyName carries "faucet" so the group's faucet sops rule encrypts it to
        # this host. NixOS runs nginx as the nginx user, which must be able to read it.
        sops.secrets = opsLib.mkSopsSecret {
          inherit name;
          inherit (group) groupName;
          groupOutPath = group.groupFlake.self.outPath;
          secretName = policy;
          keyName = "${name}-faucet-nginx-policy.conf";
          fileOwner = "nginx";
          fileGroup = "nginx";
          reloadUnits = ["nginx.service"];
          extraCfg = {format = "binary";};
        };

        services.nginx = {
          # One map key is 84 bytes and the default bucket size (cache-line, 64 here)
          # cannot hold it. This MUST be the nixpkgs option, not a raw directive in
          # commonHttpConfig: nginx requires map_hash_bucket_size to precede the first
          # `map` block, and commonHttpConfig is emitted after the module's own
          # $connection_upgrade map.
          mapHashBucketSize = 128;

          # The maps that set $faucetPolicy are in the secret. nginx refuses to start
          # on an unknown variable, so a missing or empty secret fails loudly.
          commonHttpConfig = mkAfter ''
            include ${config.sops.secrets.${policy}.path};
          '';

          virtualHosts.faucet.locations."/send-money".extraConfig = ''
            if ($faucetPolicy) {
              return 429;
            }
          '';
        };
      };

      preprodFaucet = {
        imports = [faucetNginxPolicy];
        services.cardano-faucet.serverAliases = ["faucet.preprod.${domain}" "faucet.preprod.world.dev.cardano.org"];
      };

      previewFaucet = {
        imports = [faucetNginxPolicy];
        services.cardano-faucet.serverAliases = ["faucet.preview.${domain}" "faucet.preview.world.dev.cardano.org"];
      };

      dijkstraFaucet = moduleWithSystem ({system}: _: {
        imports = [
          {
            cardano-parts.perNode.pkgs.cardano-faucet = withSystem system ({config, ...}: mkForce config.cardano-parts.pkgs.cardano-faucet-ng);
            services.cardano-faucet.serverAliases = ["faucet.dijkstra.${domain}"];
          }
          (eRel ["dijkstra1-rel-a-1" "dijkstra2-rel-b-1" "dijkstra3-rel-c-1"])
        ];
      });

      leiosFaucet = moduleWithSystem ({system}: _: {
        imports = [
          faucetNginxPolicy
          {
            cardano-parts.perNode.pkgs.cardano-faucet = withSystem system ({config, ...}: mkForce config.cardano-parts.pkgs.cardano-faucet-ng);
            services.cardano-faucet.serverAliases = ["faucet.leios.${domain}"];
          }
          (eRel ["leios1-rel-a-1" "leios2-rel-b-1" "leios3-rel-c-1"])
        ];
      });

      metadata = {
        imports = [
          config.flake.cardano-parts.cluster.groups.default.meta.cardano-metadata-service
          inputs.cardano-parts.nixosModules.profile-cardano-metadata
          inputs.cardano-parts.nixosModules.profile-cardano-postgres
          {
            services.cardano-metadata.acmeEmail = "devops@iohk.io";
            services.cardano-metadata.serverAliases = ["metadata.${domain}" "metadata.world.dev.cardano.org"];
          }
        ];
      };

      mkWorldRelayMig = worldPort: {
        networking.firewall = {
          allowedTCPPorts = [worldPort];
          extraCommands = "iptables -t nat -A PREROUTING -i ens5 -p tcp --dport ${toString worldPort} -j REDIRECT --to-port 3001";
          extraStopCommands = "iptables -t nat -D PREROUTING -i ens5 -p tcp --dport ${toString worldPort} -j REDIRECT --to-port 3001 || true";
        };
      };

      # Deprecated ~2 years ago -- remove in the near future.  Book configs
      # have not have port 30000 for a long time.  Consumers should use port 3001.
      preprodRelMig = mkWorldRelayMig 30000;

      # Keep the congestion window across idle periods between EB bursts.
      tcpKeepWindow = {
        # Relays using both profiles must set this sysctl only once.
        key = "playground-tcp-keep-window";
        boot.kernel.sysctl."net.ipv4.tcp_slow_start_after_idle" = 0;
      };

      # Use BBR on new TCP connections, including IPv6, without changing the qdisc.
      leiosTcp = {
        imports = [tcpKeepWindow];
        boot.kernelModules = ["tcp_bbr"];
        boot.kernel.sysctl."net.ipv4.tcp_congestion_control" = "bbr";
      };

      # Test larger initial route windows on one relay per pool group.
      # Ref: https://forum.cardano.org/t/problem-with-increasing-blocksize-or-processing-requirements/140044
      tcpTxOpt = {pkgs, ...}: {
        imports = [tcpKeepWindow];

        systemd.services.tcp-tx-opt = {
          after = ["network-online.target"];
          wants = ["network-online.target"];
          wantedBy = ["multi-user.target"];

          path = with pkgs; [gnugrep iproute2];
          script = ''
            set -euo pipefail

            APPEND_OPTS="initcwnd 42 initrwnd 42"

            echo "Evalulating -4 default route options..."
            DEFAULT_ROUTE=""
            while [ "$DEFAULT_ROUTE" = "" ]; do
              echo "Waiting for the -4 default route to populate..."
              sleep 2
              DEFAULT_ROUTE=$(ip route list default)
            done

            CHANGE_ROUTE() {
              PROT="$1"
              DEFAULT_ROUTE="$2"

              echo "Current default $PROT route is: $DEFAULT_ROUTE"

              if ! grep -q initcwnd <<< "$DEFAULT_ROUTE"; then
                echo "Adding tcp window size options to the $PROT default route..."
                eval ip "$PROT" route change "$DEFAULT_ROUTE" "$APPEND_OPTS"
              else
                echo "The $PROT default route already contains an initcwnd customization, skipping."
              fi
            }

            CHANGE_ROUTE "-4" "$DEFAULT_ROUTE"

            # Default ipv6 route output may look like:
            #   default via fe80::8c2:6ff:feb3:c2d dev ens5 proto ra metric 1002 expires 1795sec pref medium
            #
            # The `1795sec` arg will not be accepted in a route change
            # statement so must be filtered.
            DEFAULT_ROUTE=$(ip -6 route list default | sed 's/ expires [0-9]\+sec//')
            if [ "$DEFAULT_ROUTE" = "" ]; then
              echo "The -6 default route is not set, skipping."
            else
              CHANGE_ROUTE "-6" "$DEFAULT_ROUTE"
            fi
          '';

          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
        };
      };

      # Non-default accepted connection limits for high load relays
      hiConn = {
        services.cardano-node.extraNodeConfig = {
          AcceptedConnectionsLimit = {
            # Default node process NOFILE limit is 65535
            # If machines support sufficient bandwidth and CPU, defaults can be raised

            # Following are the node defaults:
            # hardLimit = 512
            # softLimit = 384
            # delay = 5;

            hardLimit = 1024;
            softLimit = 768;
            delay = 5;
          };
        };
      };

      leiosLogging = {
        # Leios debug traces exceed journald's burst limit, dropping events
        # needed for peer diagnostics and the derived Alloy streams.
        services.journald = {
          rateLimitInterval = "0";
          rateLimitBurst = 0;
        };

        imports = [nixosModules.leios-alloy-logs];

        # Extra debug logging when needed
        # services.cardano-node.extraNodeConfig.TraceOptions = {
        #   "BlockFetch.Client".severity = "Info";
        #   "BlockFetch.Decision" = {
        #     severity = "Debug";
        #     maxFrequency = 2.0;
        #   };
        #   "ChainSync.Client".severity = "Debug";
        #   "ChainSync.ServerHeader" = {
        #     severity = "Info";
        #     maxFrequency = 2.0;
        #   };
        #   "ChainDB.AddBlockEvent".severity = "Debug";
        #   "ChainDB.AddBlockEvent.PoppedBlockFromQueue".maxFrequency = 2.0;
        #   "ChainDB.AddBlockEvent.AddBlockValidation".severity = "Info";
        # };
      };

      # leiosMinLogging = {
      #   imports = [
      #     (nixos: {
      #       services = {
      #         cardano-node.extraNodeInstanceConfig = _: {
      #           TraceOptions = {
      #             "" = {
      #               backends = [
      #                 "EKGBackend"
      #                 "PrometheusSimple suffix 127.0.0.1 12798"
      #                 "Stdout MachineFormat"
      #               ];
      #               detail = "DNormal";
      #               severity = "Notice";
      #             };

      #             "BlockFetch.Decision".severity = "Notice";
      #             "ChainDB.AddBlockEvent".severity = "Notice";
      #             "ChainSync.Client".severity = "Notice";
      #             "Consensus.LeiosKernel".severity = "Silence";
      #             "Consensus.LeiosPeer".severity = "Silence";
      #             "LeiosFetch.Remote".severity = "Silence";
      #             "LeiosNotify.Remote".severity = "Silence";
      #             "Mempool".severity = "Silence";
      #           };
      #         };

      #         cardano-tracer.enable = false;
      #       };
      #     })
      #   ];
      # };

      amiZfs = {imports = [nixosModules.ami];};
      eZfs.services.aws.ec2.ephemeral.fsType = "zfs";
      # legacyT = {services.cardano-node.useLegacyTracing = true;};
      noBPerf = {services.blockperf.enable = false;};

      # deployIpv4 = {name, ...}: {deployment.targetHost = "${name}.ipv4";};
      #
      # hostsListByPrefix = prefix: {
      #   cardano-parts.perNode.meta.hostsList =
      #     filter (name: hasPrefix prefix name) (attrNames nixosConfigurations);
      # };

      logGc = {
        services = {
          cardano-node.extraNodeConfig = {
            TraceOptions = {
              "Resources" = {
                severity = "Debug";
                detail = "DDetailed";
                maxFrequency = 1;
              };
            };
          };
        };
      };

      # Mempool tracing for nodes whose environment silences it by default (the
      # mainnet env config ships Mempool = "Silence"; preview/preprod default to
      # "Info"). New tracing ignores the legacy `TraceMempool` key, so set the
      # namespace severity directly. Emits per-tx events (AddedTx/RemoveTxs/
      # RejectedTx); the high-frequency sub-namespaces stay silenced. For rejection
      # reasons at full detail, bump to severity = "Debug", detail = "DDetailed".
      traceMp = {
        # RejectedTx at DDetailed captures the rejection reason (ApplyTxErr), not just the txid.
        services.cardano-node.extraNodeConfig.TraceOptions = {
          "Mempool".severity = "Info";
          "Mempool.RejectedTx".detail = "DDetailed";
          "Mempool.AttemptAdd".severity = "Silence";
          "Mempool.SyncNotNeeded".severity = "Silence";
        };
      };

      # logRejected = {
      #   services = {
      #     cardano-node.extraNodeConfig = {
      #       TraceOptionResourceFrequency = 60000;
      #       TraceOptions = {
      #         "Mempool" = {
      #           severity = "Debug";
      #           detail = "DDetailed";
      #         };
      #         "Mempool.AttemptAdd" = {
      #           severity = "Debug";
      #           detail = "DDetailed";
      #         };
      #         "Mempool.SyncNotNeeded" = {
      #           severity = "Debug";
      #           detail = "DDetailed";
      #         };
      #         "TxSubmission.TxInbound" = {
      #           severity = "Debug";
      #           detail = "DDetailed";
      #         };
      #         "TxSubmission.TxOutbound" = {
      #           severity = "Debug";
      #           detail = "DDetailed";
      #         };
      #         Resources.severity = "Debug";
      #       };
      #     };
      #   };
      # };
      #
      # logSimple = nixos: {
      #   services.cardano-node.nodeConfig = let
      #     inherit (nixos.config.cardano-parts.perNode.lib) cardanoLib;
      #     inherit (nixos.config.cardano-parts.cluster.group.meta) environmentName;
      #   in
      #     mkOverride 40 (cardanoLib.environments.${environmentName}.nodeConfig
      #       // {
      #         TraceOptions = {
      #           "" = {
      #             backends = [
      #               "EKGBackend"
      #               "Forwarder"
      #               "PrometheusSimple suffix 127.0.0.1 12798"
      #               "Stdout HumanFormatColoured"
      #             ];
      #
      #             # Each tracer can specify the level of details for printing messages.
      #             # Options include `DMinimal`, `DNormal`, `DDetailed`, and `DMaximum`. If
      #             # no implementation is given, `DNormal` is chosen.
      #             detail = "DNormal";
      #
      #             # The severity levels, ranging from the least severe (`Debug`) to the
      #             # most severe (`Emergency`), provide a framework for ignoring messages
      #             # with severity levels below a globally configured severity cutoff.
      #             #
      #             # The full list of severities are:
      #             # `Debug`, `Info`, `Notice`, `Warning`, `Error`, `Critical`, `Alert` and
      #             # `Emergency`.
      #             #
      #             # To enhance severity filtering, there is also the option of `Silence`
      #             # which allows for the unconditional silencing of a specific trace,
      #             # essentially representing the deactivation of tracers -- a semantic
      #             # continuation of the functionality in the legacy system.
      #             severity = "Info";
      #           };
      #         };
      #       });
      # };
      #
      # maxVerbosity = nixos: {
      #   services.cardano-node.nodeConfig = let
      #     inherit (nixos.config.cardano-parts.cluster.group.meta) environmentName;
      #     nodeCfg = nixos.config.cardano-parts.perNode.lib.cardanoLib.environments.${environmentName}.nodeConfig;
      #   in mkOverride 10 (nodeCfg // {
      #     TraceOptions = {
      #       "" = {
      #         backends = [
      #           "EKGBackend"
      #           "Forwarder"
      #           "PrometheusSimple suffix 127.0.0.1 12798"
      #           "Stdout HumanFormatColoured"
      #         ];
      #         detail = "DDetailed";
      #         severity = "Debug";
      #       };
      #     };
      #   });
      # };
      #
      # maxVerbosityLegacy = {services.cardano-node.extraNodeConfig.TracingVerbosity = "MaximalVerbosity";};
      #
      # praosMode = {
      #   services.cardano-node = {
      #     extraNodeConfig.ConsensusMode = "PraosMode";

      #     # Useful when the peer-snapshot version is being upgraded
      #     # peerSnapshotFile = null;
      #     # useLedgerAfterSlot = -1;
      #   };
      # };

      sanchoPeers = {
        services.cardano-node-topology.extraProducers = [
          {
            address = "sancho-testnet.able-pool.io";
            port = 6002;
            # Keep explicitly non-trustable and no advertise
            trustable = true;
            advertise = false;
          }
        ];
      };

      ccfg = {services.cardano-node.configFormat = "enveloped";};
      #
      # profiled = {
      #   services.cardano-node = {
      #     rts_flags_override = ["-l" "-hi"];
      #   };
      # };
      #
      # Tig Reminders:
      #
      # Dbsync only pre-release, not any other pre-release components that `pre` module would add:
      #   tig -Sdbsync-pre-only
      #
    in {
      meta = {
        nixpkgs = import inputs.nixpkgs {
          system = "x86_64-linux";
        };

        nodeSpecialArgs =
          foldl'
          (acc: node: let
            instanceType = node: nixosConfigurations.${node}.config.aws.instance.instance_type;
            # Handle when cardano-parts isn't fully initialized (new machines)
            hasCardanoParts = config.flake ? cardano-parts && config.flake.cardano-parts ? aws;
          in
            recursiveUpdate acc (
              optionalAttrs hasCardanoParts {
                ${node} = {
                  nodeResources = {
                    inherit
                      (config.flake.cardano-parts.aws.ec2.spec.${instanceType node})
                      provider
                      coreCount
                      cpuCount
                      memMiB
                      nodeType
                      threadsPerCore
                      ;
                  };
                };
              }
            ))
          {} (attrNames nixosConfigurations);
      };

      defaults.imports = [
        inputs.cardano-parts.nixosModules.module-aws-ec2
        inputs.cardano-parts.nixosModules.profile-aws-ec2-ephemeral
        inputs.cardano-parts.nixosModules.profile-cardano-parts
        inputs.cardano-parts.nixosModules.profile-basic
        inputs.cardano-parts.nixosModules.profile-common
        inputs.cardano-parts.nixosModules.profile-grafana-alloy
        nixosModules.common
        nixosModules.ip-module-check
      ];

      # Setup cardano-world networks:
      # ---------------------------------------------------------------------------------------------------------
      # Preprod, two-thirds on release tag, one-third on pre-release tag
      preprod1-bp-a-1 = {imports = [eu-central-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preprod1") node ccfg bp mithrilRelease mithrilSignerStack (declMRel "preprod1-rel-a-1") ccMon];};
      preprod1-rel-a-1 = {imports = [eu-central-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preprod1") node ccfg rel preprodRelMig mithrilRelay (declMSigner "preprod1-bp-a-1")];};
      preprod1-rel-b-1 = {imports = [eu-west-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preprod1") node ccfg rel preprodRelMig];};
      preprod1-rel-c-1 = {imports = [us-east-2 r6a-large (ebs 80) (nodeRamPct 70) (group "preprod1") node ccfg rel preprodRelMig tcpTxOpt];};
      preprod1-dbsync-a-1 = {imports = [eu-central-1 r6a-xlarge (ebs 200) (group "preprod1") dbsync ccfg smash preprodSmash census submit-api];};
      preprod1-faucet-a-1 = {imports = [eu-central-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preprod1") node ccfg faucet faucetReleasePin preprodFaucet];};

      preprod2-bp-b-1 = {imports = [eu-west-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preprod2") node ccfg bp mithrilRelease mithrilSignerStack (declMRel "preprod2-rel-b-1")];};
      preprod2-rel-a-1 = {imports = [eu-central-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preprod2") node ccfg rel preprodRelMig];};
      preprod2-rel-b-1 = {imports = [eu-west-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preprod2") node ccfg rel preprodRelMig mithrilRelay (declMSigner "preprod2-bp-b-1")];};
      preprod2-rel-c-1 = {imports = [us-east-2 r6a-large (ebs 80) (nodeRamPct 70) (group "preprod2") node ccfg rel preprodRelMig tcpTxOpt];};

      preprod3-bp-c-1 = {imports = [us-east-2 r6a-large (ebs 80) (nodeRamPct 70) (group "preprod3") node-pre ccfg bp traceMp mithrilRelease mithrilSignerStack (declMRel "preprod3-rel-c-1")];};
      preprod3-rel-a-1 = {imports = [eu-central-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preprod3") node-pre ccfg rel traceMp preprodRelMig];};
      preprod3-rel-b-1 = {imports = [eu-west-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preprod3") node-pre ccfg rel traceMp preprodRelMig];};
      preprod3-rel-c-1 = {imports = [us-east-2 r6a-large (ebs 80) (nodeRamPct 70) (group "preprod3") node-pre ccfg rel traceMp preprodRelMig mithrilRelay (declMSigner "preprod3-bp-c-1") tcpTxOpt];};
      # ---------------------------------------------------------------------------------------------------------

      # ---------------------------------------------------------------------------------------------------------
      # Preview, one-third on release tag, two-thirds on pre-release tag
      # # Preview rebuild. Replace the old declarations one machine at a time.
      # # Remove inhibitNode per host after restoring and checking its state.
      # # Keep the BP and Mithril relay in AZ a, the in-memory relay in b and the TCP-tuned relay in c.

      # preview1-bp-a-1 = {imports = [eu-central-1 (az "a") c8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview1") node ccfg previewZfs previewLsm inhibitNode bp mithrilRelease (declMRel "preview1-rel-a-1") ccMon dmqPreviewBp];};
      # preview1-rel-a-1 = {imports = [eu-central-1 (az "a") c8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview1") node ccfg previewZfs previewLsm inhibitNode rel mithrilRelay (declMSigner "preview1-bp-a-1") (previewMesh ["preview2-rel-b-1" "preview3-rel-c-1"])];};
      # preview1-rel-a-3 = {imports = [eu-central-1 (az "c") c8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview1") node ccfg previewZfs previewLsm inhibitNode rel tcpTxOpt (previewMesh ["preview2-rel-b-3" "preview3-rel-c-3"])];};
      # preview1-dbsync-a-1 = {imports = [eu-central-1 m8id-2xlarge (ebs 250) (group "preview1") dbsync smash previewSmash submit-api census ccfg previewZfs previewLsm inhibitNode];};
      # preview1-faucet-a-1 = {imports = [eu-central-1 m8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview1") node ccfg previewZfs previewLsm inhibitNode faucet faucetReleasePin previewFaucet];};

      # preview1-test-a-1 = {imports = [eu-central-1 c8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview1") node-pre ccfg previewZfs previewLsm inhibitNode noBPerf dmqPreviewRelay];};
      # preview1-test-a-2 = {imports = [eu-central-1 m8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview1") node ccfg previewZfs inhibitNode noBPerf logGc submit-api dmqPreviewRelay];};
      # preview1-test-a-3 = {imports = [eu-central-1 c8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview1") node ccfg previewZfs previewLsm inhibitNode submit-api noBPerf];};

      # preview2-bp-b-1 = {imports = [eu-west-1 (az "a") c8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview2") node-pre ccfg previewZfs previewLsm inhibitNode bp mithrilRelease (declMRel "preview2-rel-b-1") ccMon];};
      # preview2-rel-b-1 = {imports = [eu-west-1 (az "a") c8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview2") node-pre ccfg previewZfs previewLsm inhibitNode rel mithrilRelay (declMSigner "preview2-bp-b-1") (previewMesh ["preview1-rel-a-1" "preview3-rel-c-1"])];};
      # preview2-rel-b-2 = {imports = [eu-west-1 (az "b") m8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview2") node-pre ccfg previewZfs inhibitNode rel (previewMesh ["preview1-rel-a-2" "preview3-rel-c-2"])];};

      # preview3-bp-c-1 = {imports = [us-east-2 (az "a") c8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview3") node-pre ccfg previewZfs previewLsm inhibitNode bp traceMp mithrilRelease (declMRel "preview3-rel-c-1")];};
      # preview3-rel-c-1 = {imports = [us-east-2 (az "a") c8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview3") node-pre ccfg previewZfs previewLsm inhibitNode rel traceMp mithrilRelay (declMSigner "preview3-bp-c-1") (previewMesh ["preview1-rel-a-1" "preview2-rel-b-1"])];};

      preview1-bp-a-1 = {imports = [eu-central-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preview1") node ccfg bp mithrilRelease (declMRel "preview1-rel-a-1") ccMon dmqPreviewBp];};
      preview1-rel-a-1 = {imports = [eu-central-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preview1") node ccfg rel mithrilRelay (declMSigner "preview1-bp-a-1")];};
      preview1-rel-a-2 = {imports = [eu-central-1 (az "b") m8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview1") node ccfg previewZfs inhibitNode rel (previewMesh ["preview2-rel-b-2" "preview3-rel-c-2"])];};
      preview1-rel-c-1 = {imports = [us-east-2 r6a-large (ebs 80) (nodeRamPct 70) (group "preview1") node ccfg rel tcpTxOpt];};
      preview1-dbsync-a-1 = {imports = [eu-central-1 r6a-large (ebs 250) (group "preview1") dbsync smash previewSmash submit-api census ccfg];};
      preview1-faucet-a-1 = {imports = [eu-central-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preview1") node ccfg faucet faucetReleasePin previewFaucet];};

      # Lsm and in-mem pre-release backend testing
      preview1-test-a-1 = {imports = [eu-central-1 m5ad-xlarge (ebs 80) (nodeRamPct 70) (group "preview1") node-pre ccfg lsm noBPerf dmqPreviewRelay];};
      preview1-test-a-2 = {imports = [eu-central-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preview1") node ccfg noBPerf amiZfs logGc submit-api dmqPreviewRelay];};
      preview1-test-a-3 = {imports = [eu-central-1 m5ad-xlarge (ebs 80) (nodeRamPct 70) (group "preview1") node ccfg submit-api lsm noBPerf amiZfs eZfs inhibitNode];};

      preview2-bp-b-1 = {imports = [eu-west-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preview2") node-pre ccfg bp mithrilRelease (declMRel "preview2-rel-b-1") ccMon];};
      preview2-rel-a-1 = {imports = [eu-central-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preview2") node-pre ccfg rel];};
      preview2-rel-b-1 = {imports = [eu-west-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preview2") node-pre ccfg rel mithrilRelay (declMSigner "preview2-bp-b-1")];};
      preview2-rel-b-3 = {imports = [eu-west-1 (az "c") c8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview2") node-pre ccfg previewZfs previewLsm inhibitNode rel tcpTxOpt (previewMesh ["preview1-rel-a-3" "preview3-rel-c-3"])];};

      preview3-bp-c-1 = {imports = [us-east-2 m5ad-xlarge (ebs 80) (nodeRamPct 70) (group "preview3") node-pre ccfg bp lsm traceMp mithrilRelease (declMRel "preview3-rel-c-1")];};
      # preview3-rel-a-1 = {imports = [eu-central-1 r6a-large (ebs 80) (nodeRamPct 70) (group "preview3") node-pre ccfg rel traceMp];};
      preview3-rel-c-2 = {imports = [us-east-2 (az "b") m8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview3") node-pre ccfg previewZfs inhibitNode rel traceMp (previewMesh ["preview1-rel-a-2" "preview2-rel-b-2"])];};
      preview3-rel-c-1 = {imports = [us-east-2 r6a-large (ebs 80) (nodeRamPct 70) (group "preview3") node-pre ccfg rel traceMp mithrilRelay (declMSigner "preview3-bp-c-1") tcpTxOpt];};
      preview3-rel-c-3 = {imports = [us-east-2 (az "c") c8id-xlarge (ebs 150) (nodeRamPct 70) (group "preview3") node-pre ccfg previewZfs previewLsm inhibitNode rel traceMp tcpTxOpt (previewMesh ["preview1-rel-a-3" "preview2-rel-b-3"])];};
      # ---------------------------------------------------------------------------------------------------------

      # ---------------------------------------------------------------------------------------------------------
      # Dijkstra, all on pre-release tag
      dijkstra1-bp-a-1 = {imports = [eu-central-1 t3a-medium (ebs 80) (group "dijkstra1") node-pre bp ccMon];};
      dijkstra1-rel-a-1 = {imports = [eu-central-1 t3a-medium (ebs 80) (group "dijkstra1") node-pre rel];};
      dijkstra1-rel-a-2 = {imports = [eu-central-1 t3a-medium (ebs 80) (group "dijkstra1") node-pre rel];};
      dijkstra1-rel-a-3 = {imports = [eu-central-1 t3a-medium (ebs 80) (group "dijkstra1") node-pre rel];};
      dijkstra1-dbsync-a-1 = {imports = [eu-central-1 t3a-medium (ebs 250) (group "dijkstra1") dbsync-dijkstra smash dijkstraSmash census submit-api];};
      dijkstra1-faucet-a-1 = {imports = [eu-central-1 t3a-medium (ebs 80) (group "dijkstra1") node-pre faucet dijkstraFaucet];};

      dijkstra2-bp-b-1 = {imports = [eu-west-1 t3a-medium (ebs 80) (group "dijkstra2") node-pre bp];};
      dijkstra2-rel-b-1 = {imports = [eu-west-1 t3a-medium (ebs 80) (group "dijkstra2") node-pre rel];};
      dijkstra2-rel-b-2 = {imports = [eu-west-1 t3a-medium (ebs 80) (group "dijkstra2") node-pre rel];};
      dijkstra2-rel-b-3 = {imports = [eu-west-1 t3a-medium (ebs 80) (group "dijkstra2") node-pre rel];};

      dijkstra3-bp-c-1 = {imports = [us-east-2 t3a-medium (ebs 80) (group "dijkstra3") node-pre bp traceMp];};
      dijkstra3-rel-c-1 = {imports = [us-east-2 t3a-medium (ebs 80) (group "dijkstra3") node-pre rel traceMp];};
      dijkstra3-rel-c-2 = {imports = [us-east-2 t3a-medium (ebs 80) (group "dijkstra3") node-pre rel traceMp];};
      dijkstra3-rel-c-3 = {imports = [us-east-2 t3a-medium (ebs 80) (group "dijkstra3") node-pre rel traceMp];};
      # ---------------------------------------------------------------------------------------------------------

      # ---------------------------------------------------------------------------------------------------------
      # Leios, all on custom leios prototype version
      # Remove `ccMon` until governance works in Dijkstra era
      leios1-bp-a-1 = {imports = [eu-central-1 c8id-2xlarge (ebs 300) (group "leios1") node-leios leiosBp ccMon leiosTrustedPeer metsukeAgent];};
      leios1-rel-a-1 = {imports = [eu-central-1 m8id-xlarge (ebs 300) (nodeRamPct 70) (group "leios1") node-leios nodeAllocation32m leiosRel leiosFilesNginx (eRel ["leios2-rel-b-1" "leios3-rel-c-1"])];};
      leios1-rel-a-2 = {imports = [eu-central-1 c8id-2xlarge (ebs 300) (nodeRamPct 70) (group "leios1") node-leios leiosRel (lsmPath "/ephemeral/cardano-node/lsm/") (eRel ["leios2-rel-b-2" "leios3-rel-c-2"])];};
      leios1-rel-a-3 = {imports = [eu-central-1 c8id-2xlarge (ebs 300) (nodeRamPct 70) (group "leios1") node-leios leiosRel (lsmPath "/ephemeral/cardano-node/lsm/") (eRel ["leios2-rel-b-3" "leios3-rel-c-3"])];};
      leios1-dbsync-a-1 = {
        imports = [eu-central-1 c8id-2xlarge (ebs 400) (group "leios1") node-leios dbsync-leios submit-api smash dbsyncPub (openFwTcp 5432) census (lsmPath "/ephemeral/cardano-node/lsm/")];
        # Keep both ledger UTxO tables on disk as the testnet UTxO set grows.
        # db-sync defaults to <stateDir>/lsm, separate from the node's LSM
        # session and retained with its snapshots on persistent storage.
        services.cardano-db-sync = {
          explorerConfig.ledger_backend = "lsm";
          # Retain the existing budgets while measuring LSM memory usage.
          nodeRamAvailableMiB = 6144;
          postgresRamAvailableMiB = 6144;
        };
      };
      leios1-faucet-a-1 = {imports = [eu-central-1 c8id-xlarge (ebs 300) (group "leios1") node-leios faucet leiosFaucet (lsmPath "/ephemeral/cardano-node/lsm/")];};
      leios1-centrifuge-a-1 = {imports = [eu-central-1 c8id-xlarge (ebs 300) (group "leios1") node-leios leiosCentrifuge (lsmPath "/ephemeral/cardano-node/lsm/")];};
      leios1-metsuke-a-1 = {imports = [eu-central-1 c8id-xlarge (ebs 300) (group "leios1") node-leios metsukeServer uketsukeServer (lsmPath "/ephemeral/cardano-node/lsm/")];};

      leios2-bp-b-1 = {imports = [eu-west-1 r8id-xlarge (ebs 300) (group "leios2") node-leios leiosBp leiosTrustedPeer];};
      leios2-rel-b-1 = {imports = [eu-west-1 c6id-2xlarge (ebs 300) (nodeRamPct 70) (group "leios2") node-leios leiosRel leiosFilesNginx (eRel ["leios1-rel-a-1" "leios3-rel-c-1"])];};
      leios2-rel-b-2 = {imports = [eu-west-1 c6id-2xlarge (ebs 300) (nodeRamPct 70) (group "leios2") node-leios-11-3 leiosRel (eRel ["leios1-rel-a-2" "leios3-rel-c-2"])];};
      leios2-rel-b-3 = {imports = [eu-west-1 c6id-2xlarge (ebs 300) (nodeRamPct 70) (group "leios2") node-leios leiosRel (lsmPath "/ephemeral/cardano-node/lsm/") (eRel ["leios1-rel-a-3" "leios3-rel-c-3"])];};

      leios3-bp-c-1 = {imports = [us-east-2 c8id-2xlarge (ebs 300) (group "leios3") node-leios leiosBp leiosTrustedPeer (lsmPath "/ephemeral/cardano-node/lsm/")];};
      leios3-rel-c-1 = {imports = [us-east-2 m8id-xlarge (ebs 300) (nodeRamPct 70) (group "leios3") node-leios nodeAllocation32m leiosRel leiosFilesNginx (eRel ["leios1-rel-a-1" "leios2-rel-b-1"])];};
      leios3-rel-c-2 = {imports = [us-east-2 c8id-2xlarge (ebs 300) (nodeRamPct 70) (group "leios3") node-leios leiosRel (lsmPath "/ephemeral/cardano-node/lsm/") (eRel ["leios1-rel-a-2" "leios2-rel-b-2"])];};
      leios3-rel-c-3 = {imports = [us-east-2 c8id-2xlarge (ebs 300) (nodeRamPct 70) (group "leios3") node-leios leiosRel (lsmPath "/ephemeral/cardano-node/lsm/") (eRel ["leios1-rel-a-3" "leios2-rel-b-3"])];};

      # Dedicated firehose injection machines
      # Sydney, Australia
      leiosfire5-edge-e-1 = {imports = [ap-southeast-2 c6id-2xlarge (ebs 300) (group "leiosfire5") node-leios leiosFirehose];};

      # Tokyo, Japan
      leiosfire8-edge-h-1 = {imports = [ap-northeast-1 c8id-xlarge (ebs 300) (group "leiosfire8") node-leios leiosFirehose (lsmPath "/ephemeral/cardano-node/lsm/")];};

      # California, USA
      leiosfire9-edge-i-1 = {imports = [us-west-1 c5d-2xlarge (ebs 300) (group "leiosfire9") node-leios leiosFirehose];};

      # Leios Red Team nodes.
      # These can remotely be switched between the normal haskell node and the red team "piranha" attacker node.
      # They don't go through a relay.
      # Regions for which only older generation machines with ephemeral NVMe are available are sized up to avoid compute deficiency.
      leiosred1-bp-a-1 = {imports = [eu-central-1 c8id-xlarge (ebs 300) (group "leiosred1") node-leios leiosRedTeamBp (lsmPath "/ephemeral/cardano-node/lsm/")];};
      leiosred2-bp-b-1 = {imports = [eu-west-1 c6id-2xlarge (ebs 300) (group "leiosred2") node-leios leiosRedTeamBp];};
      leiosred3-bp-c-1 = {imports = [us-east-2 c8id-xlarge (ebs 300) (group "leiosred3") node-leios leiosRedTeamBp (lsmPath "/ephemeral/cardano-node/lsm/")];};
      leiosred4-bp-d-1 = {imports = [eu-north-1 c8id-xlarge (ebs 300) (group "leiosred4") node-leios leiosRedTeamBp (lsmPath "/ephemeral/cardano-node/lsm/")];};
      leiosred5-bp-e-1 = {imports = [ap-southeast-2 c6id-2xlarge (ebs 300) (group "leiosred5") node-leios leiosRedTeamBp];};
      leiosred6-bp-f-1 = {imports = [sa-east-1 c6id-2xlarge (ebs 300) (group "leiosred6") node-leios leiosRedTeamBp];};
      leiosred7-bp-g-1 = {imports = [af-south-1 c5d-2xlarge (ebs 300) (group "leiosred7") node-leios leiosRedTeamBp (lsmPath "/ephemeral/cardano-node/lsm/")];};
      leiosred8-bp-h-1 = {imports = [ap-northeast-1 c8id-xlarge (ebs 300) (group "leiosred8") node-leios leiosRedTeamBp (lsmPath "/ephemeral/cardano-node/lsm/")];};
      leiosred9-bp-i-1 = {imports = [us-west-1 c5d-2xlarge (ebs 300) (group "leiosred9") node-leios leiosRedTeamBp];};
      leiosred10-bp-j-1 = {imports = [us-west-2 c8id-xlarge (ebs 300) (group "leiosred10") node-leios leiosRedTeamBp (lsmPath "/ephemeral/cardano-node/lsm/")];};
      # ---------------------------------------------------------------------------------------------------------
      #
      # ---------------------------------------------------------------------------------------------------------
      # Mainnet
      # Rel-a-1 is set up as a fake block producer for gc latency testing during ledger snapshots
      # Rel-a-{2,3} lsm and mdb fault tests
      # Rel-a-4 addnl current release tests
      # Dbsync-a-2 is kept in stopped state unless actively needed for testing and excluded from the machine count alert
      mainnet1-dbsync-a-1 = {imports = [eu-central-1 r5-2xlarge (ebs 1000) (group "mainnet1") dbsync ccfg submit-api smash mainnetSmash dbsyncPub (openFwTcp 5432) traceMp census {services.cardano-db-sync.nodeRamAvailableMiB = 20480;}];};
      mainnet1-dbsync-a-2 = {imports = [eu-central-1 r5-2xlarge (ebs 1000) (group "mainnet1") dbsync-pre ccfg submit-api smash mainnet2Smash traceMp {services.cardano-db-sync.nodeRamAvailableMiB = 20480;}];};
      mainnet1-rel-a-1 = {imports = [eu-central-1 r5-xlarge (ebs 400) (group "mainnet1") node ccfg bp mithrilSignerDisable ccMon logGc traceMp];};
      mainnet1-rel-a-2 = {imports = [eu-central-1 m5ad-xlarge (ebs 400) (group "mainnet1") node ccfg lsm ram8gib (openFwTcp 3001) traceMp];};
      mainnet1-rel-a-3 = {imports = [eu-central-1 m5ad-xlarge (ebs 400) (group "mainnet1") node-pre ccfg lsm ram8gib (openFwTcp 3001) traceMp];};
      mainnet1-rel-a-4 = {imports = [eu-central-1 r5-xlarge (ebs 400) (group "mainnet1") node-pre ccfg logGc (openFwTcp 3001) traceMp];};
      # ---------------------------------------------------------------------------------------------------------

      # ---------------------------------------------------------------------------------------------------------
      # Misc
      misc1-metadata-a-1 = {imports = [eu-central-1 t3a-large (ebs 80) (group "misc1") metadata nixosModules.cardano-ipfs];};
      misc1-webserver-a-1 = {imports = [eu-central-1 t3a-medium (ebs 80) (group "misc1") webserver (varnishRamPct 50)];};
      misc1-wg-a-1 = {imports = [eu-central-1 t3a-medium (ebs 80) (group "misc1") nixosModules.wg-r2-tunnel disableAlertCount];};
      misc1-wg-b-1 = {imports = [eu-north-1 t3-medium (ebs 80) (group "misc1") nixosModules.wg-r2-tunnel disableAlertCount];};
      # ---------------------------------------------------------------------------------------------------------

      # ---------------------------------------------------------------------------------------------------------
      # Sanchonet temporary machines, for disaster recovery testing with the community
      sanchonet1-bp-a-1 = {imports = [eu-central-1 r6a-large (ebs 80) (nodeRamPct 70) (group "sanchonet1") node-pre ccfg bp];};
      sanchonet1-dbsync-a-1 = {imports = [eu-central-1 r6a-xlarge (ebs 250) (group "sanchonet1") dbsync-pre ccfg smash sanchonetSmash ccMon census submit-api];};
      sanchonet1-rel-a-1 = {imports = [eu-central-1 r6a-large (ebs 80) (nodeRamPct 70) (group "sanchonet1") node-pre ccfg rel traceMp sanchoPeers ccfg];};
      # ---------------------------------------------------------------------------------------------------------
    };

    flake.colmenaHive = inputs.cardano-parts.inputs.colmena.lib.makeHive self.outputs.colmena;
  }
