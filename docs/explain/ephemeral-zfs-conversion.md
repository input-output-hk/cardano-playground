# Converting a host to ephemeral zfs

## Why

AWS instance store (`/ephemeral`) survives a reboot but is **wiped by any
instance stop/start**, and it comes back as blank devices. Several hosts keep
state there that is expensive to rebuild:

* lsm hosts put the UTxO-HD session there (`lsmDatabasePath`).
* leios hosts put the VolatileDB there, and with `immOnEphemeral` the whole
  chain db -- `immutable/`, `volatile/`, `ledger/`, `gsm/`, `leios.*.db`.

Without this work a stop/start means replaying from genesis or resyncing. On
`preview1-test-a-3` on 2026-09-26 that cost a 427-restart crash loop followed by
a two-hour replay.

Setting cardano-parts' `profile-aws-ec2-ephemeral` to an `fsType` of `zfs`
makes `/ephemeral` a zfs pool instead of an ext2 filesystem, snapshots it every
20 minutes, replicates each snapshot to the root pool, and receives it back
when the devices come up blank. A stop/start
then costs a restore from a snapshot at most 20 minutes old.

## Does the host qualify?

It needs a **zfs root pool** (`tank`) to replicate into. That comes from the
`amiZfs` module, which selects a zfs-rooted AMI -- an image choice, not a
switchable option.

```bash
just ssh <host> -t "'findmnt -n /; zpool list'"
```

> **Quoting through `just ssh`.** The recipe interpolates its arguments into a
> nushell script, and your shell strips the outer quotes before `just` ever sees
> them -- so nu parses whatever is left. A bare `;` becomes a nu statement
> separator and the tail runs *locally*; a bare `*` globs *locally*. Anything
> containing `;`, `|`, `&&`, `*`, `$` or a newline therefore needs the nested
> form `-t "'...'"`, where the single quotes survive into the script and nu
> passes the whole thing through as one argument. Single commands without
> metacharacters are fine unquoted or singly quoted.

`tank/root zfs` means yes. `ext4` with `zpool: command not found` means no, and
the host cannot be converted without a reimage -- `amiZfs` on an existing
machine changes nothing, since tofu carries `lifecycle { ignore_changes = ["ami"] }`.

The runtime check above is authoritative. To see which hosts the config gives a
zfs root to, there are two sources: the `group` helper grants `amiZfs` to every
host whose group starts with `leios` or `dijkstra`, and individual hosts can
carry it directly:

```bash
grep -nE 'hasPrefix "(leios|dijkstra)" name' flake/colmena.nix
grep -oE "^ +[a-z0-9-]+ = \{imports = \[[^]]*amiZfs" flake/colmena.nix |
  sed -E 's/ = \{imports.*//;s/^ +//'
```

Anything in neither set has an ext4 root and cannot be converted without a
reimage.

Also check there is room on `tank` for a full copy of `/ephemeral` plus deltas:

```bash
just ssh <host> -t "'df -h /ephemeral; zfs list -o name,used,avail tank'"
```

## The pieces

| what | where | does |
|---|---|---|
| `ephemeralZfs` | `flake/colmena.nix` | sets the upstream profile's `fsType` to `zfs`: creates or imports the pool, mounts `instance-store/state` at `/ephemeral`, snapshots and replicates to `tank/ephemeral-backup`, restores on blank devices |
| `ephemeral-zfs-seed` | shipped on `PATH` by the `ephemeralZfs` binding | seeds the backup from the current ext2 contents, so the first zfs boot restores rather than coming up empty |
| `ephemeral-zfs-selftest.sh` | `scripts/playground/` | exercises every zfs path the module takes, on throwaway file-backed pools |
| `zfs-extra-datasets` | `nixosModules.zfs-extra-datasets` | for state that must persist but must not be replicated -- see "Regenerable bulk" below |

## Converting

Each step exists because of the one before it. The ordering is not optional.

### 1. Clear the way

```bash
just ssh <host> -t "'zfs list -t snapshot | grep ephemeral-backup'"
```

A stale `tank/ephemeral-backup` from an earlier attempt blocks the seed, which
refuses rather than overwrite a restore point. Destroy it deliberately:
`zfs destroy -r tank/ephemeral-backup`.

Then clear anything in `/ephemeral` you do not want copied into the backup and
retained in every snapshot taken after it:

```bash
just ssh <host> -t "'du -sh /ephemeral/*'"
```

On the leios hosts that usually means manual staging pulls (`w40-artifact/` and
its successors, around 6G each) and leftovers from a prototype migration
(`db-<env>.w39-old/`, `lsm.w39-old/`). On `leios1-rel-a-3` those were most of
its 22G, so clearing them first is the difference between a seed of minutes and
one of seconds.

### 2. Wire it up

Add `ephemeralZfs` to the host's imports in `flake/colmena.nix`. No host
imports it yet, deliberately.

An lsm host whose `ledger/` sits on a different volume from the lsm session
must not be converted while the pinned cardano-parts carries no
`profile-cardano-node-lsm-reconcile`. A restore brings the session back older
than `ledger/`, and the ledger db open throws `ErrSnapshotDoesNotExist` rather
than falling back to an older snapshot. Leios lsm hosts are the exception:
`volatileDatabasePath` puts `ledger/` on the instance store beside the
session, so the two are always wiped and restored together and there is
nothing to reconcile.

#### Hosts on the bare `lsm` alias

`lsm` is defined as `lsmPath "/ephemeral/cardano-node/"`, so the lsm session
root *is* `/ephemeral/cardano-node/` and the session's own files sit directly in
it:

```
/ephemeral/cardano-node/
├── active/
├── lock
├── metadata
└── snapshots/
```

To list the hosts still on it -- the trailing character class is what keeps
`lsmPath` and the `/lsm/` inside a path from matching:

```bash
grep -oE "^ +[a-z0-9-]+ = \{imports = \[.* lsm[] ]" flake/colmena.nix |
  sed -E 's/ = \{imports.*//;s/^ +//'
```

Everything else that is lsm uses `lsmPath ".../lsm/"` already.

**This is not something the conversion requires.** `ephemeralZfs` does not care
where the session lives, and converting a bare-alias host works fine. Moving the
session into a `lsm/` subdirectory is a separate tidy-up that is convenient to
fold into the same maintenance window, because both want the node stopped.

The reason to do it: the session root must be empty or an existing session, so
anything else written there corrupts it. `leios.db` used to land in exactly that
spot and produced `ErrSessionDirCorrupted`. Since leios prototype w38 the leios
partitions follow the node's own db paths and are no longer configurable, so
this is now defensive rather than load-bearing -- but every other lsm host is
already on the subdirectory, and matching them is one less thing to reason about.

**If you change `lsm` to `lsmPath ".../lsm/"` without moving the directory**,
the node opens an *empty* session at the new path. Every `ledger/<slot>` in the
chain db then has no tables: with `profile-cardano-node-lsm-reconcile`
deployed they are all dropped and the node replays from genesis; without it --
which is every host today -- the node throws `ErrSnapshotDoesNotExist` and
crash-loops. On preview that replay is about two
hours. On mainnet, considerably more.

Check what you are starting from, and that the two sides agree:

```bash
just ssh <host> -t 'ls /ephemeral/cardano-node/'
just ssh <host> -t 'ls /var/lib/cardano-node/db-<env>/ledger/ /ephemeral/cardano-node/snapshots/'
```

The first should show `active lock metadata snapshots` (bare) or a single `lsm`
(already moved). The two listings from the second must contain the same slot
numbers -- that pairing is what the move has to preserve.

Then make the config change here, and do the directory move in step 4 while the
node is down. It is a rename within one filesystem, so it is instantaneous
regardless of session size.

### 3. Dry-run the deploy

```bash
just apply <host> dry-activate
```

Changes nothing. Read the restart list: the `/ephemeral` mount unit changes from
ext2 to zfs, so it will be restarted.

### 4. Stop what holds `/ephemeral`, then apply

`switch-to-configuration` restarts changed `.mount` units unconditionally --
there is no `X-RestartIfChanged` escape for mounts -- so an open file under
`/ephemeral` makes the unmount fail EBUSY and the switch dies partway.

**The mount unit does not have to be the thing that changed.**
`ephemeral.mount` carries `requires = ["ephemeral-setup.service"]`, so any edit
that lands in the setup script's *text* restarts that service and takes the
mount down with it -- and the node down with the mount. The script embeds the
option values (`recordSize`, `sync`, `compression`, the pool and dataset
names), so changing one of those is enough, even though none of them appears
anywhere in the mount unit.

Deploying a `recordSize` change and nothing else to `preview1-test-a-3` on
2026-11-13 tore the chain down in reverse dependency order:

```
Stopping cardano-node node 0 service...
cardano-node-lsm-reconcile.service: Deactivated successfully.
ephemeral-post-mount.service: Deactivated successfully.
ephemeral.mount: Deactivated successfully.
ephemeral-setup.service: Deactivated successfully.
```

Systemd stops whatever declares the dependency, so the node came down in order
and the switch completed -- 33 seconds, session intact, replay from a snapshot
rather than genesis. What it cannot stop on your behalf is anything holding a
file under `/ephemeral` without declaring it, which is where the EBUSY comes
from. So the stop below is the rule for **any** deploy that touches this
module, not just for the conversion.

(`lsof` rather than `fuser`: psmisc is not installed on these hosts. Given a
mount point, `lsof` lists everything open on that filesystem, without `+D`'s
walk of the directory tree.)

```bash
just ssh <host> -t 'systemctl stop cardano-node'   # plus nginx and any artifact timers
just ssh <host> -t 'lsof /ephemeral'               # expect no rows
just apply <host>
```

**On a block producer this is a forge outage**, not a blip: the node is down
for this step, the seed and the stop/start. On a relay the peers cover it; on
`leios{1,2,3}-bp-*` or a red-team bp nobody does, so schedule it against the
leader schedule rather than treating it as routine.

#### Moving the session, if you decided to

Do this between the stop and the apply, with the node down.

```bash
just ssh <host> -t "'
  set -eu
  cd /ephemeral/cardano-node
  if [ -d lsm ]; then echo lsm/ exists already, nothing to move; exit 0; fi
  mkdir lsm
  find . -maxdepth 1 -mindepth 1 ! -name lsm -exec mv -t lsm/ {} +
  chown -R cardano-node:cardano-node lsm
  ls -la lsm
'"
```

Four things that form is careful about, each of which has a way of going wrong:

* **It moves whatever is there**, rather than a list of names. A session is
  currently `active/`, `lock`, `metadata` and `snapshots/`, but hardcoding those
  means a future version that adds a fifth entry leaves it behind -- producing
  both an incomplete session and a polluted session root, which is the
  `ErrSessionDirCorrupted` shape.
* **That is only safe because these hosts are not leios hosts.** On a leios host
  `/ephemeral/cardano-node/` also holds `db-leios/`, which must *not* be swept
  into the session. All four bare-alias hosts run `node-pre` or `node`, so the
  session is the only thing in there. Do not copy this onto a leios host.
* **It chowns.** `mkdir` as root leaves `lsm/` owned by root and the node cannot
  write to it. `ephemeral-post-mount` does a recursive chown when it runs, which
  masks this if the move happens before the apply -- but relying on ordering for
  correctness is how it bites someone who does the steps in a different order.
* **It is idempotent and shell-portable.** Re-running it is a no-op, and it
  avoids brace expansion, which needs bash on the far side of `ssh`.

Then confirm the pairing survived, before going anywhere near the stop/start:

```bash
just ssh <host> -t 'ls /var/lib/cardano-node/db-<env>/ledger/ /ephemeral/cardano-node/lsm/snapshots/'
```

Expect `Devices hold a non-zfs filesystem (ext2); keeping the legacy mount.` The
module adopts the existing ext2 volume rather than destroying it. **Nothing is
converted yet** -- that only happens on a boot with blank devices.

If you moved the session, confirm the node came back on it rather than building
a new one. The two slot listings must still match:

```bash
just ssh <host> -t 'ls /var/lib/cardano-node/db-<env>/ledger/ /ephemeral/cardano-node/lsm/snapshots/'
```

A `ledger/` slot with no matching `snapshots/` entry means the move did not
take, and the node will throw `ErrSnapshotDoesNotExist` on its next start. It
is much cheaper to notice now than after the stop/start.

### 5. Seed

```bash
just seed-ephemeral-zfs <host> --dry-run
just seed-ephemeral-zfs <host> --leave-stopped
```

The seed stops the node, pauses the snapshot timer, copies `/ephemeral` into a
fresh `tank/ephemeral-backup`, snapshots it, and verifies the copy. Because the
node is stopped the copy is quiesced rather than crash-consistent, and the lsm
session and `ledger/` are pinned to the same instant.

Without this, the first zfs boot creates an **empty** dataset. What that costs
depends on where `immutable/` lives, so check before relying on either answer:

```bash
just ssh <host> -t 'ls -d /ephemeral/cardano-node/db-<env>/immutable'
```

* **Not there** (the usual case): the immutable chain is on the root volume and
  survives, so the node replays the ledger over it. Expensive, recoverable,
  unattended.
* **There** -- any `immOnEphemeral` host -- the immutable chain goes with the
  pool and there is nothing to replay from. Recovery is a full resync or a
  restore from somebody's published artifact. On `leios1-rel-a-1` and
  `leios1-bp-a-1` that is 57G and 50G of `/ephemeral` respectively, all of it
  chain state.

So on an `immOnEphemeral` host the seed is not an optimisation, it is the
difference between a slow boot and a rebuild. Read the dry run's verify pass
before going near the stop/start.

`--leave-stopped` is right when you are going straight into the stop/start:
nothing moves between the seed and the wipe, so the restore is exact.

### 6. Stop and start the instance

From the AWS console or CLI. A reboot will not do -- the instance store is only
released on a stop.

### 7. Verify

```bash
just ssh <host> -t 'journalctl -u ephemeral-setup -b'
just ssh <host> -t 'findmnt -n /ephemeral'
just ssh <host> -t 'systemctl show cardano-node -p NRestarts -p ExecMainStartTimestamp'
```

Good looks like:

```
Device filesystem types: empty
Devices are blank, creating pool instance-store across 1 vdev(s)...
Restoring instance-store/state from tank/ephemeral-backup@autosnap-<stamp>...
```

then `instance-store/state zfs` as the mount, and the node starting once.

`No backup snapshot to restore, creating an empty instance-store/state` means
the seed did not take. Stop and work out why before the node replays from
genesis.

Replication resumes on its own. Both sides should share a snapshot, which is
what makes the next send incremental:

```bash
just ssh <host> -t "'zfs list -H -t snapshot -o name,guid | grep autosnap | tail -4'"
```

## Rolling back

**You cannot simply deploy mainline.** The devices hold a zfs pool, the upstream
ext2 profile refuses to format a non-empty device, and the mount fails -- which
is exactly the crash loop `preview1-test-a-3` sat in from 2026-09-17 to
2026-09-26, 427 restarts at 17 minutes each.

Going back means deploying the ext2 config **and** stopping/starting the
instance, so the pool is wiped and the devices come back blank.

Where `ledger/` is on the **root** volume -- the bare-`lsm` hosts -- clear
`/var/lib/cardano-node/db-<env>/ledger/` in the same window too, or the node
throws `ErrSnapshotDoesNotExist` on snapshots whose tables went with the pool.
Leios hosts need nothing extra: `ledger/` is on the instance store beside the
session, so the stop/start takes both together.

## Regenerable bulk

Anything rewritten wholesale on a timer is the worst thing to keep in the
replicated dataset: it costs its full size in new blocks every cycle, retained
across every snapshot. A 6.7G artifact republished hourly pins roughly 74G
across the 12 hours of snapshots the source keeps.

Put such things on the root pool with `zfs-extra-datasets`, which creates a
dataset as a sibling of `tank/root`. It survives the stop/start, and the rolling
snapshotter never sees it because `profile-zfs-snapshots` names one dataset and
does not recurse. See `artifactsOnTank` in `flake/colmena.nix`.

## The selftest

Run it on the target host before committing it to a stop/start. It builds
throwaway file-backed pools under its own `mktemp` directory and never touches
`/ephemeral`, the instance store devices, or `tank`'s real datasets.

```bash
just scp scripts/playground/ephemeral-zfs-selftest.sh <host>:/tmp/
just ssh <host> -t 'bash /tmp/ephemeral-zfs-selftest.sh'
just ssh <host> -t 'rm -f /tmp/ephemeral-zfs-selftest.sh'
```

