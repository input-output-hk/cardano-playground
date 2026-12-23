# nixosModule: zfs-extra-datasets
#
# Attributes available on nixos module import:
#   config.services.zfs-extra-datasets.enable
#   config.services.zfs-extra-datasets.datasets.<name>.pool
#   config.services.zfs-extra-datasets.datasets.<name>.mountPoint
#   config.services.zfs-extra-datasets.datasets.<name>.recordSize
#
# Tips:
#   * For state that has to outlive an instance stop/start but has no business
#     in the rolling snapshots: a republished artifact, a cache, anything a
#     timer rewrites whole. On the root pool it survives the stop/start; as a
#     sibling of the snapshotted dataset it costs nothing per cycle.
#
# Notes:
#   `ec2.zfs.datasets` cannot do this. Its own description says it is "used only
#   at image creation time, and does not attempt to declaratively create or
#   manage datasets on an existing system", and for any dataset carrying a
#   `mount` it emits a `fileSystems` entry -- so pointing it at an existing host
#   declares a boot-time mount for a dataset that does not exist. This module
#   creates them at runtime instead and mounts them through systemd, which works
#   the same on a fresh image and on a host that has been running for months.
#
#   Being outside the snapshot scope is a consequence of pool layout rather than
#   anything enforced here: cardano-parts' `profile-zfs-snapshots` snapshots one
#   named dataset non-recursively (`tank/root` by default), so a sibling is never
#   captured. Point that module at a parent, or make it recursive, and these
#   datasets start being snapshotted like anything else.
#
#   Nothing here is playground specific, and the snapshot property above is a
#   fact about cardano-parts' `profile-zfs-snapshots` rather than about this
#   repo, so this module would sit just as well upstream. It is parked here
#   until it has a user: `artifactsOnTank` in `flake/colmena.nix` is still
#   commented out, so nothing imports this on any host, and the claim that it
#   composes correctly with the snapshotter has never actually run. Move it to
#   cardano-parts once that binding is live.
{
  flake.nixosModules.zfs-extra-datasets = {
    config,
    lib,
    pkgs,
    ...
  }: let
    inherit (lib) concatMapStrings escapeShellArg getExe hasPrefix mapAttrsToList mkIf mkOption optionalString;
    inherit (lib.types) attrsOf bool nullOr str submodule;

    cfg = config.services.zfs-extra-datasets;

    declared =
      mapAttrsToList (name: v: {
        inherit (v) mountPoint recordSize pool;
        dataset = "${v.pool}/${name}";
      })
      cfg.datasets;

    setupScript = pkgs.writeShellApplication {
      name = "zfs-extra-datasets-setup";
      runtimeInputs = with pkgs; [config.boot.zfs.package coreutils gnugrep];
      text = ''
        set -euo pipefail

        ${concatMapStrings (d: ''
            if ! zpool list -H -o name 2>/dev/null | grep -qxF ${escapeShellArg d.pool}; then
              echo "pool ${d.pool} is not imported, so ${d.dataset} cannot be created." >&2
              echo "this host is probably not the zfs-rooted image this expects." >&2
              exit 1
            fi

            if zfs list -H -o name ${escapeShellArg d.dataset} >/dev/null 2>&1; then
              echo "${d.dataset} already exists."
            else
              echo "Creating ${d.dataset} for ${d.mountPoint}."
              # -p so a nested name brings its parents with it, and legacy so the
              # mount below owns mounting rather than zfs doing it behind us.
              zfs create -p -o mountpoint=legacy ${optionalString (d.recordSize != null) "-o recordsize=${d.recordSize} "}${escapeShellArg d.dataset}
            fi
          '')
          declared}
      '';
    };
  in {
    key = ./zfs-extra-datasets.nix;

    options.services.zfs-extra-datasets = {
      enable = mkOption {
        type = bool;
        default = cfg.datasets != {};
        description = "Whether to create and mount the declared datasets. On by default once any are declared.";
      };

      datasets = mkOption {
        type = attrsOf (submodule {
          options = {
            pool = mkOption {
              type = str;
              default = "tank";
              description = "Existing pool to create it in. The root pool is what makes it survive a stop/start.";
            };

            mountPoint = mkOption {
              type = str;
              description = "Absolute path to mount it at.";
            };

            recordSize = mkOption {
              type = nullOr str;
              default = null;
              description = ''
                Set `recordsize` on creation, or inherit from the pool when null.
                Worth setting to 1M for large files written and read whole.
              '';
            };
          };
        });
        default = {};
        description = ''
          Datasets to create if absent and mount, keyed by their name under
          `pool`. Created at runtime by a oneshot the mounts order against, so
          this works on an existing host as well as a fresh image.
        '';
      };
    };

    config = mkIf cfg.enable {
      assertions =
        map (d: {
          assertion = hasPrefix "/" d.mountPoint;
          message = "services.zfs-extra-datasets.datasets: ${d.dataset} has mountPoint \"${d.mountPoint}\", which is not absolute.";
        })
        declared;

      boot.supportedFilesystems = ["zfs"];

      systemd.services.zfs-extra-datasets-setup = {
        description = "Create declared zfs datasets if absent";
        wantedBy = ["multi-user.target"];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = getExe setupScript;
        };
      };

      systemd.mounts =
        map (d: {
          description = "Extra zfs dataset ${d.dataset}";
          what = d.dataset;
          where = d.mountPoint;
          type = "zfs";
          options = "defaults";
          requires = ["zfs-extra-datasets-setup.service"];
          after = ["zfs-extra-datasets-setup.service"];
          wantedBy = ["multi-user.target"];

          # A mount unit's default dependencies order it before local-fs.target,
          # which is itself before sysinit.target, which every ordinary service
          # is after -- so depending on the setup unit closes a cycle that
          # systemd breaks by deleting jobs. Dropping the defaults removes the
          # local-fs.target edge; the umount ones are the part worth keeping.
          conflicts = ["umount.target"];
          before = ["umount.target"];

          unitConfig = {
            DefaultDependencies = false;
            ConditionPathIsMountPoint = "!${d.mountPoint}";
          };
        })
        declared;
    };
  };
}
