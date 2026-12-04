# Step: create the backbone pools' keys.
#
# Port of cardano-parts job-create-stake-pool-keys. Owner and reward stake
# keys derive from a per-group mnemonic with `cardano-cli key
# derive-from-mnemonic`, which yields the same keys as the job's
# cardano-address pipeline (1852H/1815H/<account>H/2/0).
#
# Output, in the layout cardano-parts secrets and colmena expect:
#   <root>/groups/<group>/deploy/<pool>{.opcert,-vrf.*,-kes.*,-bls.*,-cold.vkey,-bulk.creds}
#   <root>/groups/<group>/no-deploy/<pool>-{owner.mnemonic,owner-stake.*,reward-stake.*,cold.*,pool.id}
#   <root>/groups/<group>/no-deploy/bulk.creds.pools.json
#   <root>/bulk.creds.node.json   bootstrap plus every pool, BLS keys as 4th entry, for the local node
#   <root>/bulk.creds.synth.json  the same without BLS keys: db-synthesizer
#                                 (consensus 5.0.0.0) rejects 4-entry credentials
use std/log
use tools.nu
use node.nu
use tx.nu
use checks.nu

# A fresh chain is at KES period 0 when the keys are made.
const KES_PERIOD = "0"

# Pools have BLS vote keys exactly when the chain starts in dijkstra.
export def bls [spec: record]: nothing -> bool {
  $spec.genesis.start_era == dijkstra
}

export def create-keys [spec: record, root: path]: nothing -> nothing {
  let groups = $root | path join groups
  if ($groups | path exists) {
    error make {msg: $"($groups) exists; pool keys are created once per respin"}
  }
  let cli = tools cli $spec
  let magic = $spec.network_magic | into string
  let era = $spec.genesis.start_era

  for group in ($spec.pools | group-by --to-table group) {
    let dir = $groups | path join $group.group
    let deploy = $dir | path join deploy
    let no_deploy = $dir | path join no-deploy
    mkdir $deploy $no_deploy
    let mnemonic = $no_deploy | path join owner.mnemonic
    tools exec $cli latest key generate-mnemonic --size 24 --out-file $mnemonic | ignore

    for p in ($group.items | enumerate) {
      let pool = $p.item
      let d = {|suffix| $deploy | path join $"($pool.name)($suffix)" }
      let n = {|suffix| $no_deploy | path join $"($pool.name)($suffix)" }

      cp $mnemonic (do $n "-owner.mnemonic")
      # Account 0 receives rewards for every pool of the group; pool i owns
      # account i + 1, as in the job.
      stake-key $cli $mnemonic 0 (do $n "-reward-stake")
      stake-key $cli $mnemonic ($p.index + 1) (do $n "-owner-stake")
      for role in [owner reward] {
        (tools exec $cli latest stake-address build
          --stake-verification-key-file (do $n $"-($role)-stake.vkey")
          --testnet-magic $magic
          --out-file (do $n $"-($role)-stake.addr")) | ignore
      }

      (tools exec $cli latest node key-gen
        --cold-signing-key-file (do $n "-cold.skey")
        --verification-key-file (do $n "-cold.vkey")
        --operational-certificate-issue-counter-file (do $n "-cold.counter")) | ignore
      # Block producers keep a copy of the cold vkey for shell aliases.
      cp (do $n "-cold.vkey") (do $d "-cold.vkey")
      tools exec $cli latest node key-gen-VRF --signing-key-file (do $d "-vrf.skey") --verification-key-file (do $d "-vrf.vkey") | ignore
      tools exec $cli latest node key-gen-KES --signing-key-file (do $d "-kes.skey") --verification-key-file (do $d "-kes.vkey") | ignore
      if (bls $spec) {
        tools exec $cli $era node key-gen-BLS --signing-key-file (do $d "-bls.skey") --verification-key-file (do $d "-bls.vkey") | ignore
      }
      tools exec $cli latest stake-pool id --cold-verification-key-file (do $n "-cold.vkey") --out-file (do $n "-pool.id") | ignore
      (tools exec $cli latest node issue-op-cert
        --kes-period $KES_PERIOD
        --kes-verification-key-file (do $d "-kes.vkey")
        --operational-certificate-issue-counter-file (do $n "-cold.counter")
        --cold-signing-key-file (do $n "-cold.skey")
        --out-file (do $d ".opcert")) | ignore
      [(creds $deploy $pool.name)] | to json | save (do $d "-bulk.creds")
    }

    $group.items | each {|pool| creds $deploy $pool.name } | to json | save ($no_deploy | path join bulk.creds.pools.json)
    rm $mnemonic
  }

  let bootstrap = open ($root | path join genesis envs $spec.env bootstrap-pool bulk.creds.bootstrap.json)
  let synth = $spec.pools | each {|pool| creds ($groups | path join $pool.group deploy) $pool.name }
  # A pool with a BLS key gets it as a fourth entry, so the local node votes
  # on endorser blocks; the bootstrap pool has none.
  let node = $spec.pools | zip $synth | each {|p|
    let bls = $groups | path join $p.0.group deploy $"($p.0.name)-bls.skey"
    if (bls $spec) { $p.1 | append (open --raw $bls | from json) } else { $p.1 }
  }
  $bootstrap | append $synth | to json | save ($root | path join bulk.creds.synth.json)
  $bootstrap | append $node | to json | save ($root | path join bulk.creds.node.json)
}

# Holds after create-keys: every pool has its keys, the opcert matches its
# keys, and the pool id names its cold key.
export def check-keys [spec: record, root: path]: nothing -> nothing {
  let cli = tools cli $spec
  for pool in $spec.pools {
    let dir = $root | path join groups $pool.group
    let n = {|suffix| $dir | path join no-deploy $"($pool.name)($suffix)" }
    let d = {|suffix| $dir | path join deploy $"($pool.name)($suffix)" }
    let wanted = [
      (do $d ".opcert") (do $d "-vrf.skey") (do $d "-kes.skey") (do $d "-cold.vkey") (do $d "-bulk.creds")
      (do $n "-cold.skey") (do $n "-owner-stake.skey") (do $n "-reward-stake.skey") (do $n "-pool.id")
    ] | append (if (bls $spec) { [(do $d "-bls.skey") (do $d "-bls.vkey")] } else { [] })
    let missing = $wanted | where {|f| not ($f | path exists) }
    if ($missing | is-not-empty) {
      error make {msg: $"($pool.name) lacks ($missing | str join ', ')"}
    }
    let id = tools exec $cli latest stake-pool id --cold-verification-key-file (do $n "-cold.vkey") | str trim
    if $id != (open --raw (do $n "-pool.id") | str trim) {
      error make {msg: $"($pool.name) pool.id does not match its cold key"}
    }
  }
  for file in [bulk.creds.node.json bulk.creds.synth.json] {
    let all = open ($root | path join $file)
    if ($all | length) != ($spec.pools | length) + 1 {
      error make {msg: $"($file) has ($all | length) entries, expected bootstrap plus ($spec.pools | length) pools"}
    }
  }
}

def stake-key [cli: path, mnemonic: path, account: int, base: path]: nothing -> nothing {
  (tools exec $cli latest key derive-from-mnemonic
    --stake-key-with-number 0
    --account-number ($account | into string)
    --mnemonic-from-file $mnemonic
    --signing-key-file $"($base).skey") | ignore
  let extended = $"($base).xvkey"
  tools exec $cli latest key verification-key --signing-key-file $"($base).skey" --verification-key-file $extended | ignore
  tools exec $cli latest key non-extended-key --extended-verification-key-file $extended --verification-key-file $"($base).vkey" | ignore
  rm $extended
}

# A node's bulk credentials: its opcert, VRF and KES signing key envelopes.
def creds [deploy: path, name: string]: nothing -> list {
  [".opcert" "-vrf.skey" "-kes.skey"] | each {|s| open --raw ($deploy | path join $"($name)($s)") | from json }
}

# Register every backbone pool in one tx: stake address registrations, pool
# registrations, owner delegations and pledge outputs. One tx, because a
# second would spend the rich UTxO before the first reaches a block.
export def register [spec: record, root: path]: nothing -> nothing {
  let cli = tools cli $spec
  let era = $spec.genesis.start_era
  let pparams = tx pparams $spec $root
  let rich = tx rich $spec $root

  let groups = $spec.pools | group-by --to-table group | each {|group|
    let dir = $root | path join groups $group.group
    let n = {|pool, suffix| $dir | path join no-deploy $"($pool)($suffix)" }
    let d = {|pool, suffix| $dir | path join deploy $"($pool)($suffix)" }
    let txdir = $root | path join txs pool-registration-certs $group.group
    mkdir $txdir
    let cert = {|name| $txdir | path join $"($name).cert" }
    let first = $group.items | first | get name
    let metadata_url = $"($spec.pool_network.metadata_base_url)/($group.group).json"
    let metadata_file = tools repo-path static pools.play.dev.cardano.org $"($group.group).json"
    let metadata_hash = tools exec $cli latest stake-pool metadata-hash --pool-metadata-file $metadata_file | str trim

    # The group's pools share one reward account; register it once.
    (tools exec $cli $era stake-address registration-certificate
      --stake-verification-key-file (do $n $first "-reward-stake.vkey")
      --key-reg-deposit-amt ($pparams.stakeAddressDeposit | into string)
      --out-file (do $cert reward-registration)) | ignore
    tools exec $cli latest address build --payment-verification-key-file $"($rich).vkey" --stake-verification-key-file (do $n $first "-reward-stake.vkey") --testnet-magic ($spec.network_magic | into string)
    | save --force (do $n $first "-reward-payment-stake.addr")

    let per_pool = $group.items | each {|pool|
      let p = $pool.name
      (tools exec $cli $era stake-address registration-certificate
        --stake-verification-key-file (do $n $p "-owner-stake.vkey")
        --key-reg-deposit-amt ($pparams.stakeAddressDeposit | into string)
        --out-file (do $cert $"($p)-owner-registration")) | ignore
      let bls = if (bls $spec) { [--bls-signing-key-file (do $d $p "-bls.skey")] } else { [] }
      (tools exec $cli $era stake-pool registration-certificate
        --testnet-magic ($spec.network_magic | into string)
        --cold-verification-key-file (do $n $p "-cold.vkey")
        --vrf-verification-key-file (do $d $p "-vrf.vkey")
        --pool-pledge ($pool.pledge | into string)
        --pool-cost ($pool.cost | into string)
        --pool-margin ($pool.margin | into string)
        --pool-reward-account-verification-key-file (do $n $p "-reward-stake.vkey")
        --pool-owner-stake-verification-key-file (do $n $p "-owner-stake.vkey")
        --single-host-pool-relay $spec.pool_network.relay_host
        --pool-relay-port ($spec.pool_network.relay_port | into string)
        --metadata-url $metadata_url
        --metadata-hash $metadata_hash
        ...$bls
        --out-file (do $cert $"($p)-registration")) | ignore
      (tools exec $cli $era stake-address stake-delegation-certificate
        --stake-verification-key-file (do $n $p "-owner-stake.vkey")
        --cold-verification-key-file (do $n $p "-cold.vkey")
        --out-file (do $cert $"($p)-owner-delegation")) | ignore
      let owner_addr = tools exec $cli latest address build --payment-verification-key-file $"($rich).vkey" --stake-verification-key-file (do $n $p "-owner-stake.vkey") --testnet-magic ($spec.network_magic | into string) | str trim
      $owner_addr | save --force (do $n $p "-owner-payment-stake.addr")
      {
        certs: [(do $cert $"($p)-owner-registration") (do $cert $"($p)-registration") (do $cert $"($p)-owner-delegation")]
        keys: [(do $n $p "-cold.skey") (do $n $p "-owner-stake.skey")]
        out: $"($owner_addr)+($pool.pledge)"
      }
    }

    {
      certs: ([(do $cert reward-registration)] | append ($per_pool | get certs | flatten))
      keys: ((do $n $first "-reward-stake.skey") | append ($per_pool | get keys | flatten))
      outs: ($per_pool | get out)
    }
  }

  let txid = tx submit $spec $root pool-registration {
    certs: ($groups | get certs | flatten)
    keys: ($groups | get keys | flatten)
    outs: ($groups | get outs | flatten)
    ins: [(tx rich-largest $spec $root)]
    proposals: []
    votes: []
  }
  log info $"pool registration submitted: ($txid)"
}

# What keeps the pools from being registered with their owners delegating
# to them; empty once they are.
export def check-registered [spec: record, root: path]: nothing -> list<string> {
  let cli = tools cli $spec
  let registered = tx query $spec $root stake-pools --output-json
  $spec.pools | each {|pool|
    let n = {|suffix| $root | path join groups $pool.group no-deploy $"($pool.name)($suffix)" }
    let id = tools exec $cli latest stake-pool id --cold-verification-key-file (do $n "-cold.vkey") --output-bech32 | str trim
    if $id not-in $registered {
      $"($pool.name) ($id) is not registered"
    } else {
      let info = tx query $spec $root stake-address-info --address (open --raw (do $n "-owner-stake.addr") | str trim)
      let delegated = $info | get --optional 0.stakeDelegation.stakePoolBech32
      if $delegated != $id { $"($pool.name) owner delegates to ($delegated), not ($id)" }
    }
  } | compact
}
