#!/usr/bin/env bash
# Validate the zfs code paths in cardano-parts' profile-aws-ec2-ephemeral
# against a throwaway file backed pool, before committing a host to a
# stop/start.
#
# Run it on the target host, as root:
#   bash ephemeral-zfs-selftest.sh
#
# Safety:
#   * Touches only its own mktemp dir under /var/tmp and its own pool name.
#   * Never reads or writes the instance store devices, /ephemeral, or tank.
#   * Cleans up on any exit path, including failure.
#
# Deliberately NOT tested: the legacy ext2 fallback. Exercising it would mean
# creating a second filesystem labelled "ephemeral", which would make
# /dev/disk/by-label/ephemeral ambiguous on a host whose real volume still uses
# it -- a worse risk than the one this script removes.
set -euo pipefail

# Must match the module's defaults; update both together.
POOL=ephemeralselftest
DATASET="$POOL/state"
ASHIFT=12
COMPRESSION=off
RECORDSIZE=16K
SYNC=standard
PREFIX=autosnap
KEEP=3 # not the module's 36: just enough snapshots to exercise the prune arithmetic

# Stands in for the module's backup.dataset on persistent storage. A separate
# pool, so send/recv genuinely crosses a volume boundary the way it will on a
# real host (tank vs the instance store).
BACKUP_POOL=ephemeralselftestbackup
BACKUP="$BACKUP_POOL/ephemeral-backup"

failures=0
skips=0
step() { printf '\n== %s\n' "$*"; }
ok() { printf '   PASS  %s\n' "$*"; }
bad() {
  printf '   FAIL  %s\n' "$*"
  failures=$((failures + 1))
}
# Not a failure, but it must not pass silently either: a step that quietly
# disappears is how you end up believing something was covered.
skip() {
  printf '   SKIP  %s\n' "$*"
  skips=$((skips + 1))
}

# Compare a zfs property against what the module asks for.
expect_prop() {
  local target="$1" prop="$2" want="$3" got
  got=$(zfs get -H -o value "$prop" "$target")
  if [ "$got" = "$want" ]; then
    ok "$target $prop=$got"
  else
    bad "$target $prop=$got, expected $want"
  fi
}

if [ "$(id -u)" -ne 0 ]; then
  echo "Must run as root: zpool/zfs/mount are all privileged." >&2
  exit 1
fi

for p in "$POOL" "$BACKUP_POOL"; do
  if zpool list -H -o name 2>/dev/null | grep -qxF "$p"; then
    echo "A pool named $p already exists; refusing to touch it." >&2
    exit 1
  fi
done

WORKDIR=$(mktemp -d /var/tmp/ephemeral-zfs-selftest.XXXXXX)
MNT="$WORKDIR/mnt"

# Invoked via `trap ... EXIT` below, which shellcheck cannot see.
# shellcheck disable=SC2329
cleanup() {
  set +e
  printf '\n== cleanup\n'
  # Holds must go before destroy, or destroy refuses.
  zfs list -H -t snapshot -o name -d 1 "$DATASET" 2>/dev/null | while read -r s; do
    zfs release -r "$PREFIX" "$s" 2>/dev/null
  done
  # Every mount this script makes lives under $WORKDIR; deepest first.
  findmnt -rno TARGET | grep -F "$WORKDIR" | sort -r | while read -r m; do
    umount "$m" 2>/dev/null
  done
  for p in "$POOL" "$BACKUP_POOL"; do
    zpool list -H -o name 2>/dev/null | grep -qxF "$p" && zpool destroy -f "$p"
  done
  rm -rf "$WORKDIR"
  for p in "$POOL" "$BACKUP_POOL"; do
    if zpool list -H -o name 2>/dev/null | grep -qxF "$p"; then
      printf '   WARNING pool %s still present, remove it by hand\n' "$p"
    fi
  done
  printf '   removed %s\n' "$WORKDIR"
}
trap cleanup EXIT
mkdir -p "$MNT"

printf 'workdir: %s\npool:    %s\nzfs:     %s\n' "$WORKDIR" "$POOL" "$(zfs version | head -1)"

# Two vdevs, so the multi-device striping the module relies on is covered as
# well as the single-device case.
truncate -s 2G "$WORKDIR/vdev1.img"
truncate -s 2G "$WORKDIR/vdev2.img"
truncate -s 2G "$WORKDIR/backup.img"

step "zpool create (module's exact options)"
if zpool create -f \
  -o ashift=$ASHIFT \
  -o cachefile=none \
  -O atime=off \
  -O xattr=sa \
  -O compression=$COMPRESSION \
  -O mountpoint=none \
  "$POOL" "$WORKDIR/vdev1.img" "$WORKDIR/vdev2.img"; then
  ok "pool created"
else
  bad "zpool create rejected the module's options"
  exit 1
fi

if [ "$(zpool list -H -o name | grep -cxF "$POOL")" = 1 ]; then
  ok "detection: zpool list -H -o name | grep -qxF matches"
else
  bad "detection: the module's already-imported check would miss this pool"
fi

printf '   vdev layout (expect two top level vdevs, striped):\n'
zpool status "$POOL" | sed 's/^/     /'

expect_prop "$POOL" mountpoint none
expect_prop "$POOL" atime off
expect_prop "$POOL" xattr sa
expect_prop "$POOL" compression "$COMPRESSION"

# Mirrors the module's backup resolution; keep the two in sync. The setup
# script takes no arguments and keys off the real instance store devices, so it
# cannot be pointed at a fixture and run directly. The subshell carries the
# module's own shell options, so a regression aborts here exactly as it would
# on the host.
resolve_latest() (
  set -euo pipefail
  local latest=""
  if [ -n "$BACKUP" ] && zfs list -H -o name "$BACKUP" >/dev/null 2>&1; then
    latest=$(zfs list -H -t snapshot -o name -s creation -d 1 "$BACKUP" | tail -1)
  fi
  printf '%s' "$latest"
)

step "first boot: resolving the backup when it does not exist yet"
# Before choosing between a restore and an empty dataset, the module resolves
# the newest snapshot on $BACKUP. A machine that has never replicated has
# nothing to resolve: `zfs list` exits non-zero, and inside
# `LATEST=$(zfs list ... | tail -1)` under `set -euo pipefail` that status ends
# the script -- stderr hidden, nothing logged, the pool already created. That
# is a first boot dying straight after zpool create, which a destroy and
# rebuild reproduced.
#
# Neither the backup pool nor the dataset exists yet here; on a real host the
# pool is tank and only the dataset is missing. `zfs list` exits non-zero for
# both, which is the fact the guard rests on.
if zfs list -H -o name "$BACKUP" >/dev/null 2>&1; then
  bad "$BACKUP exists already; this step cannot test the first boot case"
else
  ok "zfs list exits non-zero for an absent $BACKUP"
  # Called as a plain command and never from an `if` condition: bash suppresses
  # errexit inside anything a condition invokes, including a function that sets
  # it again, which would make this step pass against the very code it exists
  # to reject.
  set +e
  latest=$(resolve_latest)
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    bad "resolution aborted under pipefail; a first boot dies after zpool create"
  elif [ -n "$latest" ]; then
    bad "resolution returned '$latest' with no backup present"
  else
    ok "resolution survived pipefail, leaving the empty dataset path reachable"
  fi
fi

step "zfs create (module's exact options)"
if zfs create \
  -o mountpoint=legacy \
  -o recordsize=$RECORDSIZE \
  -o sync=$SYNC \
  "$DATASET"; then
  ok "dataset created"
else
  bad "zfs create rejected the module's options"
  exit 1
fi

expect_prop "$DATASET" mountpoint legacy
expect_prop "$DATASET" recordsize "$RECORDSIZE"
expect_prop "$DATASET" sync "$SYNC"

step "zfs mount -a must ignore a legacy dataset"
zfs mount -a
if mount | grep -qF " on $MNT "; then
  bad "zfs mount -a mounted it; nixos zfs-mount.service would race the mount unit"
else
  ok "legacy dataset untouched by zfs mount -a"
fi

step "mount -t zfs, the mount unit's operation"
if mount -t zfs "$DATASET" "$MNT"; then
  ok "mounted $DATASET at $MNT"
else
  bad "mount -t zfs failed; the mount.zfs helper is missing or the dataset is wrong"
  exit 1
fi

if [ "$(findmnt -n -o FSTYPE --target "$MNT")" = zfs ]; then
  ok "findmnt reports zfs"
else
  bad "findmnt does not report zfs at $MNT"
fi

# What the post mount script does.
mkdir -p "$MNT/cardano-node"
if id cardano-node >/dev/null 2>&1; then
  chown -R cardano-node:cardano-node "$MNT/cardano-node" && ok "chown to cardano-node works"
else
  printf '   SKIP  no cardano-node user on this host\n'
fi
dd if=/dev/urandom of="$MNT/cardano-node/probe" bs=1M count=16 status=none
ok "wrote 16MiB into the dataset"

step "snapshot and prune, keep=$KEEP"
for i in $(seq 1 $((KEEP + 2))); do
  # Distinct stamps without waiting a second between snapshots.
  zfs snapshot "$DATASET@$PREFIX-2026010${i}T000000Z"
done
# A held snapshot must survive pruning: `zfs destroy` refuses it, so a prune
# that does not skip holds fails every cycle from then on.
zfs hold "$PREFIX" "$DATASET@$PREFIX-20260101T000000Z"
ok "created $((KEEP + 2)) snapshots, one of them held"

# Verbatim from the module's snapshot script; keep the two in sync.
toPrune=()
while IFS=$'\t' read -r name userrefs; do
  stamp=${name#"$DATASET@$PREFIX-"}
  [ "$stamp" = "$name" ] && continue
  [[ $stamp =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || continue
  [ "$userrefs" = 0 ] && toPrune+=("$name")
done < <(zfs list -H -t snapshot -o name,userrefs -s creation -d 1 "$DATASET" 2>/dev/null || true)

printf '   prune candidates (held one must be absent): %s\n' "${toPrune[*]:-none}"
if [ "${#toPrune[@]}" -eq $((KEEP + 1)) ]; then
  ok "prune loop parsed the list and skipped the held snapshot"
else
  bad "prune loop found ${#toPrune[@]} candidates, expected $((KEEP + 1))"
fi

prune=$((${#toPrune[@]} - KEEP))
for ((i = 0; i < prune; i++)); do
  zfs destroy "${toPrune[i]}" && printf '   pruned %s\n' "${toPrune[i]}"
done

remaining=$(zfs list -H -t snapshot -o name -d 1 "$DATASET" | wc -l)
if [ "$remaining" -eq $((KEEP + 1)) ]; then
  ok "$remaining snapshots left: $KEEP retained plus the held one"
else
  bad "$remaining snapshots left, expected $((KEEP + 1))"
fi

step "export and import, the reboot path"
umount "$MNT"
zpool export "$POOL"
if zpool import -d "$WORKDIR" 2>/dev/null | grep -qE "^[[:space:]]*pool: $POOL$"; then
  ok "importable pool is discoverable the way the module greps for it"
else
  bad "the module's 'zpool import | grep pool:' probe would not find it"
fi

if zpool import -f -N -d "$WORKDIR" -o cachefile=none "$POOL"; then
  ok "imported with -f -N -o cachefile=none"
else
  bad "import with the module's flags failed"
  exit 1
fi

if mountpoint -q "$MNT"; then
  bad "-N did not suppress mounting"
else
  ok "-N left it unmounted for the mount unit to handle"
fi

mount -t zfs "$DATASET" "$MNT"
if [ -s "$MNT/cardano-node/probe" ]; then
  ok "data survived the export/import round trip"
else
  bad "probe file missing after re-import"
fi

step "replication: full send to persistent storage"
zpool create -f -o ashift=$ASHIFT -o cachefile=none -O mountpoint=none \
  "$BACKUP_POOL" "$WORKDIR/backup.img"
zfs snapshot "$DATASET@$PREFIX-20260201T000000Z"
if zfs send "$DATASET@$PREFIX-20260201T000000Z" | zfs recv -u -F "$BACKUP"; then
  ok "full send created $BACKUP"
else
  bad "full send failed"
  exit 1
fi
if [ "$(zfs get -H -o value mounted "$BACKUP")" = no ]; then
  ok "recv -u left the backup unmounted"
else
  bad "backup dataset got mounted; -u did not hold"
fi

# Mirrors the module's incremental base discovery; keep the two in sync.
# Matches on guid rather than name, walking newest-first by creation: a name
# can be destroyed and reused for a different snapshot, and only the autosnap
# stamps happen to sort chronologically.
newest_common() {
  local dstguids name guid
  dstguids=$(zfs list -H -t snapshot -o guid -d 1 "$2" 2>/dev/null)
  while IFS=$'\t' read -r name guid; do
    if grep -qxF "$guid" <<<"$dstguids"; then
      printf '%s\n' "${name#*@}"
      return
    fi
  done < <(zfs list -H -t snapshot -o name,guid -s creation -d 1 "$1" 2>/dev/null | tac)
}

# Snapshots on $1 that the module itself created, for counting only. Pruning
# uses this restriction; base selection deliberately does not.
ours() {
  zfs list -H -t snapshot -o name -s creation -d 1 "$1" 2>/dev/null \
    | sed "s|^.*@||" \
    | grep -E "^$PREFIX-[0-9]{8}T[0-9]{6}Z$" || true
}

step "replication: incremental send"
dd if=/dev/urandom of="$MNT/cardano-node/probe2" bs=1M count=8 status=none
zfs snapshot "$DATASET@$PREFIX-20260202T000000Z"
base=$(newest_common "$DATASET" "$BACKUP")
if [ "$base" = "$PREFIX-20260201T000000Z" ]; then
  ok "incremental base resolved to $base"
else
  bad "incremental base was '$base', expected $PREFIX-20260201T000000Z"
fi
if zfs send -i "$DATASET@$base" "$DATASET@$PREFIX-20260202T000000Z" | zfs recv -u -F "$BACKUP"; then
  ok "incremental send applied"
else
  bad "incremental send failed"
fi
if [ "$(ours "$BACKUP" | wc -l)" -eq 2 ]; then
  ok "backup holds 2: one per successful replication"
else
  bad "backup holds $(ours "$BACKUP" | wc -l) snapshots, expected 2"
fi

# Regression test for the 2026-09-15 wedge on preview1-test-a-3: an operator
# snapshot taken between two autosnaps stalled replication permanently. Under
# the old design -- base chosen only from autosnap names, sent with -I -- the
# manual snapshot rode along in every later stream and the receive refused it
# once it was already on the destination, so the base could never advance.
step "regression: a manual snapshot in the range must not wedge replication"
zfs snapshot "$DATASET@premove"
dd if=/dev/urandom of="$MNT/cardano-node/probe3" bs=1M count=4 status=none
zfs snapshot "$DATASET@$PREFIX-20260203T000000Z"
base=$(newest_common "$DATASET" "$BACKUP")
if [ "$base" = "$PREFIX-20260202T000000Z" ]; then
  ok "base skipped the manual snapshot and resolved to $base"
else
  bad "base was '$base', expected $PREFIX-20260202T000000Z"
fi
if zfs send -i "$DATASET@$base" "$DATASET@$PREFIX-20260203T000000Z" | zfs recv -u -F "$BACKUP"; then
  ok "replication survived a manual snapshot in the range"
else
  bad "replication wedged on the manual snapshot -- the original failure"
fi
if zfs list -H -t snapshot -o name -d 1 "$BACKUP" | grep -q '@premove$'; then
  bad "the manual snapshot reached the backup; -i should not carry intermediates"
else
  ok "-i left the manual snapshot behind, as intended"
fi
# ...and the next cycle must still advance, which is what actually broke.
base=$(newest_common "$DATASET" "$BACKUP")
if [ "$base" = "$PREFIX-20260203T000000Z" ]; then
  ok "base advanced to $base for the following cycle"
else
  bad "base stuck at '$base'; it would re-send the same range forever"
fi

step "restore after a simulated stop/start"
sum_before=$(md5sum "$MNT/cardano-node/probe" | cut -d' ' -f1)
umount "$MNT"
zpool destroy "$POOL"
ok "destroyed $POOL, standing in for the instance store being wiped"
zpool create -f -o ashift=$ASHIFT -o cachefile=none -O atime=off -O xattr=sa \
  -O compression=$COMPRESSION -O mountpoint=none \
  "$POOL" "$WORKDIR/vdev1.img" "$WORKDIR/vdev2.img"
latest=$(zfs list -H -t snapshot -o name -s creation -d 1 "$BACKUP" | tail -1)
if zfs send "$latest" | zfs recv -u "$DATASET"; then
  ok "restored $DATASET from $latest"
else
  bad "restore failed"
  exit 1
fi
# The module sets these explicitly because a plain send carries no properties.
zfs set mountpoint=legacy "$DATASET"
zfs set recordsize=$RECORDSIZE "$DATASET"
zfs set sync=$SYNC "$DATASET"
expect_prop "$DATASET" mountpoint legacy
expect_prop "$DATASET" recordsize "$RECORDSIZE"
mount -t zfs "$DATASET" "$MNT"
if [ "$(md5sum "$MNT/cardano-node/probe" | cut -d' ' -f1)" = "$sum_before" ]; then
  ok "restored data matches the pre-wipe checksum"
else
  bad "restored probe file differs from the original"
fi
if [ -s "$MNT/cardano-node/probe2" ]; then
  ok "the incrementally sent file came back too"
else
  bad "probe2 missing, the incremental was not in the restored stream"
fi
if [ -n "$(comm -12 <(ours "$DATASET" | sort) <(ours "$BACKUP" | sort))" ]; then
  ok "restored dataset shares a snapshot with the backup, so the next send is incremental"
else
  bad "no shared snapshot after restore; every future send would be a full one"
fi

step "recordsize: send/recv must not reblock data already written"
# The restore above asserts recordsize=16K, but only because the script sets it
# after the recv -- a plain send carries no properties, so that check proves the
# `zfs set` worked and nothing more. Neither it nor the property itself says
# anything about blocks already on disk, and the module documents that
# `zfs send | zfs recv` leaves them at their original size. Write at 64K,
# receive into a 16K parent, and read the file's actual block size back.
SRC="$POOL/reblock-src"
DST="$BACKUP_POOL/reblock-dst"
src_mnt="$WORKDIR/reblock-src"
dst_mnt="$WORKDIR/reblock-dst"
mkdir -p "$src_mnt" "$dst_mnt"
zfs create -o mountpoint=legacy -o recordsize=64K "$SRC"
mount -t zfs "$SRC" "$src_mnt"
dd if=/dev/urandom of="$src_mnt/probe64k" bs=1M count=8 status=none
sum64k=$(md5sum "$src_mnt/probe64k" | cut -d' ' -f1)
zfs snapshot "$SRC@reblock"
umount "$src_mnt"
# The parent carries 16K and a plain send carries no properties, so the received
# dataset inherits 16K rather than the source's 64K.
zfs set recordsize=$RECORDSIZE "$BACKUP_POOL"
if zfs send "$SRC@reblock" | zfs recv -u "$DST"; then
  ok "sent a 64K dataset into a $RECORDSIZE parent"
else
  bad "send into the $RECORDSIZE parent failed"
fi
expect_prop "$DST" recordsize "$RECORDSIZE"
zfs set mountpoint=legacy "$DST"
mount -t zfs "$DST" "$dst_mnt"
dst_inode=$(stat -c %i "$dst_mnt/probe64k")
if [ "$(md5sum "$dst_mnt/probe64k" | cut -d' ' -f1)" = "$sum64k" ]; then
  ok "the file written at 64K survived the round trip intact"
else
  bad "the received copy differs from the source"
fi
umount "$dst_mnt"
# zdb reads the pool config from a cachefile, and both pools were created with
# cachefile=none to match the module. Pointing it at a throwaway one costs
# nothing and is undone when the pool is destroyed.
cache="$WORKDIR/zpool.cache"
zpool set cachefile="$cache" "$BACKUP_POOL"
dblk=$(zdb -U "$cache" -dddd "$DST" "$dst_inode" 2>/dev/null |
  awk -v o="$dst_inode" '$1 == o { print $4; exit }')
case "$dblk" in
  64K)
    ok "received blocks are still 64K under recordsize=$RECORDSIZE: recv does not reblock"
    ;;
  "$RECORDSIZE")
    bad "received blocks are $dblk: recv DID reblock, and the module's note is wrong"
    ;;
  "")
    skip "zdb reported no block size for object $dst_inode; reblocking unverified"
    ;;
  *)
    skip "zdb reported dblk=$dblk, neither 64K nor $RECORDSIZE; reblocking unverified"
    ;;
esac

step "result"
if [ "$failures" -eq 0 ]; then
  printf '   all checks passed; the module'\''s zfs paths work on this host\n'
else
  printf '   %d check(s) failed\n' "$failures"
fi
if [ "$skips" -ne 0 ]; then
  printf '   %d step(s) skipped, and are therefore untested here\n' "$skips"
fi
exit "$failures"
