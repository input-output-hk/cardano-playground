#!/usr/bin/env bash
# Seed the ephemeral zfs module's backup dataset from the CURRENT contents of
# /ephemeral, so that the first instance stop/start restores instead of coming
# up empty.
#
# Why this exists: the module replicates /ephemeral to persistent storage on a
# timer, but that only starts once the zfs pool exists -- which first happens at
# the very stop/start you want protection for. Without seeding, that first boot
# creates an empty dataset, and every ledger snapshot on the chain db volume is
# left with no tables to go with it. On a host carrying
# cardano-node-lsm-reconcile those snapshots are dropped and the node replays
# from genesis -- on preview, ~6M blocks. On a host without it the node exits on
# ErrSnapshotDoesNotExist at the ledger db open instead, and keeps doing it on
# every start.
#
# Seeding also gets you a *quiesced* copy rather than a crash-consistent one,
# because cardano-node is stopped for the duration, and it pins the lsm session
# and the chain db's ledger/ directory to the same instant.
#
# Run on the target host, as root:
#   bash ephemeral-zfs-seed.sh --dry-run     # plan and space check only
#   bash ephemeral-zfs-seed.sh               # do it
#
# The seed only matters for the first boot on zfs. After that the module's own
# timer keeps the backup current and supersedes it.
set -euo pipefail

# Defaults for a standalone run. The module's wrapper overrides all three
# from its own options, so these only apply when running the script directly.
SRC=/ephemeral
BACKUP=tank/ephemeral-backup
RECORDSIZE=16K
PREFIX=autosnap
NODE_UNIT=cardano-node.service
TIMER_UNIT=ephemeral-zfs-snapshots.timer
RECONCILE_UNIT=cardano-node-lsm-reconcile.service
STAGE=/mnt/ephemeral-seed
HEADROOM_PCT=10

DRY_RUN=false
ASSUME_YES=false
LEAVE_STOPPED=false

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

  -n, --dry-run        Run every check and print the plan, change nothing.
  -y, --yes            Skip the confirmation prompt.
      --leave-stopped  Leave cardano-node stopped, for an immediate stop/start.
                       Default is to restart it: the seed stays a valid, if
                       older, restore point, and the node replaying forward
                       from it after the stop/start is cheap.
      --backup DATASET Destination dataset (default: $BACKUP).
      --recordsize SZ  Dataset recordsize (default: $RECORDSIZE).
      --prefix PREFIX  Snapshot name prefix (default: $PREFIX).
  -h, --help           This text.

The nixos module ships a wrapper that passes --backup, --recordsize and
--prefix from its own options, so the deployed copy cannot drift from them.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    -n | --dry-run) DRY_RUN=true ;;
    -y | --yes) ASSUME_YES=true ;;
    --leave-stopped) LEAVE_STOPPED=true ;;
    --backup)
      shift
      BACKUP="${1:?--backup needs a dataset}"
      ;;
    --recordsize)
      shift
      RECORDSIZE="${1:?--recordsize needs a value}"
      ;;
    --prefix)
      shift
      PREFIX="${1:?--prefix needs a value}"
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

say() { printf '%s\n' "$*"; }
die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

# Echo a command, and run it unless this is a dry run.
run() {
  printf '  + %s\n' "$*"
  $DRY_RUN || "$@"
}

[ "$(id -u)" -eq 0 ] || die "must run as root: zfs, rsync and systemctl are all privileged"

# ---------------------------------------------------------------- preflight --
say "== preflight"

mountpoint -q "$SRC" || die "$SRC is not a mountpoint; there is nothing to seed"
SRC_FS=$(findmnt -n -o FSTYPE --target "$SRC")
say "   source:      $SRC ($SRC_FS)"

if zfs list -H -o name "$BACKUP" >/dev/null 2>&1; then
  # On a converted host the module's timer owns this dataset, so "destroy and
  # retry" would throw away the live restore point and its snapshot history.
  if [ "$SRC_FS" = zfs ]; then
    die "$SRC is already zfs and $BACKUP exists, so this host is converted and the module's timer maintains the backup. Seeding is only for the ext2 to zfs migration; there is nothing to do here."
  fi
  die "$BACKUP already exists. If a previous seed left it stale, destroy it deliberately first: zfs destroy -r $BACKUP"
fi

PARENT="${BACKUP%/*}"
zfs list -H -o name "$PARENT" >/dev/null 2>&1 ||
  die "parent dataset $PARENT does not exist"

# Apparent size, so the estimate stays conservative against a compressed or
# sparse destination.
SRC_BYTES=$(du -sb "$SRC" | cut -f1)
AVAIL_BYTES=$(zfs get -Hp -o value available "$PARENT")
NEED_BYTES=$((SRC_BYTES + SRC_BYTES * HEADROOM_PCT / 100))

say "   destination: $BACKUP (parent $PARENT)"
say "   to copy:     $(numfmt --to=iec "$SRC_BYTES")"
say "   available:   $(numfmt --to=iec "$AVAIL_BYTES")"
say "   required:    $(numfmt --to=iec "$NEED_BYTES") (with ${HEADROOM_PCT}% headroom)"

[ "$AVAIL_BYTES" -ge "$NEED_BYTES" ] ||
  die "not enough space on $PARENT: need $(numfmt --to=iec "$NEED_BYTES"), have $(numfmt --to=iec "$AVAIL_BYTES")"

[ -e "$STAGE" ] && die "$STAGE already exists; remove it or pick another staging path"

NODE_WAS_ACTIVE=false
if systemctl is-active --quiet "$NODE_UNIT"; then
  NODE_WAS_ACTIVE=true
  say "   $NODE_UNIT is running and will be stopped for the copy"
else
  say "   $NODE_UNIT is not running"
fi

# Whether a stale restored session is survivable turns on this unit, so report
# it with the other preflight facts; the note at the end says what it changes.
HAS_RECONCILE=false
if systemctl cat "$RECONCILE_UNIT" >/dev/null 2>&1; then
  HAS_RECONCILE=true
  say "   $RECONCILE_UNIT is present"
else
  say "   $RECONCILE_UNIT is ABSENT -- see the note at the end"
fi

TIMER_WAS_ACTIVE=false
if systemctl is-active --quiet "$TIMER_UNIT" 2>/dev/null; then
  TIMER_WAS_ACTIVE=true
  say "   $TIMER_UNIT is active and will be paused, so no snapshot lands mid-copy"
fi

STAMP=$(date -u +%Y%m%dT%H%M%SZ)
SNAP="$BACKUP@$PREFIX-$STAMP"
# The stamp format matters: restore takes the newest snapshot regardless of
# name, but the module's replication only treats "<prefix>-<UTC stamp>" as an
# incremental base. Matching it here keeps the first post-restore send
# incremental instead of a full one.
say "   snapshot:    $SNAP"

if $DRY_RUN; then
  say ""
  say "== plan (dry run, nothing below was executed)"
  say "  + systemctl stop $TIMER_UNIT              # if active"
  say "  + systemctl stop $NODE_UNIT               # if active"
  say "  + zfs create -o recordsize=$RECORDSIZE -o mountpoint=$STAGE $BACKUP"
  say "  + rsync -aHAX --delete $SRC/ $STAGE/"
  say "  + zfs set mountpoint=legacy $BACKUP"
  say "  + zfs snapshot $SNAP"
  say "  + rsync -aHAXn --itemize-changes $SRC/ ... # verify pass"
  say "  + systemctl start $NODE_UNIT              # unless --leave-stopped"
  say ""
  say "   all checks passed; re-run without --dry-run to apply"
  exit 0
fi

if ! $ASSUME_YES; then
  say ""
  printf 'Stop %s and seed %s? [y/N] ' "$NODE_UNIT" "$BACKUP"
  read -r reply
  case "$reply" in
    y | Y | yes | YES) ;;
    *)
      say "aborted, nothing changed"
      exit 0
      ;;
  esac
fi

# ------------------------------------------------------------------ execute --
COMPLETED=false
# shellcheck disable=SC2329  # invoked via trap
finish() {
  set +e
  mountpoint -q "$STAGE" && umount "$STAGE"
  [ -d "$STAGE" ] && rmdir "$STAGE" 2>/dev/null
  # A failure between the `zfs create -o mountpoint=$STAGE` above and the reset
  # near the end would otherwise leave the dataset auto-mounting at a stale path
  # on the next boot. Receives into a mounted dataset do still succeed, so this
  # is tidiness rather than correctness.
  if zfs list -H -o name "$BACKUP" >/dev/null 2>&1; then
    zfs set mountpoint=legacy "$BACKUP"
  fi
  if ! $COMPLETED; then
    printf '\n!! seeding did not complete\n' >&2
    zfs list -H -o name "$BACKUP" >/dev/null 2>&1 &&
      printf '!! %s exists but may be incomplete; destroy it before retrying\n' "$BACKUP" >&2
    if $NODE_WAS_ACTIVE; then
      printf '!! restarting %s\n' "$NODE_UNIT" >&2
      systemctl start "$NODE_UNIT"
    fi
  fi
  if $TIMER_WAS_ACTIVE; then systemctl start "$TIMER_UNIT"; fi
  # Must end on a success: a false final command in an EXIT trap becomes the
  # script's exit status, so the guard above would report failure on every host
  # where the timer was not running.
  return 0
}
trap finish EXIT

say ""
say "== quiescing"
$TIMER_WAS_ACTIVE && run systemctl stop "$TIMER_UNIT"
if $NODE_WAS_ACTIVE; then
  run systemctl stop "$NODE_UNIT"
  # A clean stop is the point: it closes the lsm session properly, so the copy
  # is quiesced rather than crash-consistent.
  say "   $NODE_UNIT stopped; the lsm session is closed"
fi

say ""
say "== copying"
run zfs create -o "recordsize=$RECORDSIZE" -o "mountpoint=$STAGE" "$BACKUP"
# -aHAX preserves the cardano-node ownership, hardlinks and xattrs. The session
# lock file is copied along with everything else: it is part of the on-disk
# session layout, and the lock itself is advisory and not held once the node has
# stopped.
run rsync -aHAX --delete --info=progress2 "$SRC/" "$STAGE/"

say ""
say "== verifying"
CHANGES=$(rsync -aHAXn --itemize-changes "$SRC/" "$STAGE/" | wc -l)
if [ "$CHANGES" -eq 0 ]; then
  say "   PASS  a second rsync pass finds nothing left to transfer"
else
  die "verify pass reports $CHANGES differing entries; leaving $BACKUP for inspection"
fi

say ""
say "== snapshotting"
run zfs set mountpoint=legacy "$BACKUP"
run zfs snapshot "$SNAP"
zfs list -H -t snapshot -o name,used,refer "$SNAP" | sed 's/^/   /'

COMPLETED=true

say ""
if $LEAVE_STOPPED; then
  say "== done; $NODE_UNIT left stopped, ready for the instance stop/start"
else
  $NODE_WAS_ACTIVE && run systemctl start "$NODE_UNIT"
  say "== done"
  say "   The seed is a point-in-time copy, so if the node runs on before the"
  say "   stop/start, the session restored on that boot comes back older than"
  say "   the ledger/ directory it is paired with."
  if $HAS_RECONCILE; then
    say "   $RECONCILE_UNIT then drops the ledger"
    say "   snapshots it cannot serve and the node replays forward from an"
    say "   older one, which is cheap."
  else
    say "   Nothing on this host drops the snapshots left unservable by that"
    say "   gap: cardano-node exits on ErrSnapshotDoesNotExist at the ledger"
    say "   db open and repeats it on every start. Either re-run with"
    say "   --leave-stopped, which keeps the copy and ledger/ in step until"
    say "   the stop/start, or add the module before stopping the instance."
  fi
fi

say ""
say "   Next: stop/start the instance. On boot, ephemeral-setup creates the"
say "   pool, finds $SNAP, and receives it into the new dataset. Watch with:"
say "     journalctl -u ephemeral-setup -u ephemeral-post-mount -b"
