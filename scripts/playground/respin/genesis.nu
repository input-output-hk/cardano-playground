# Step: generate genesis files, node config and network keys.
#
# Port of cardano-parts job-gen-custom-node-config-data-ng plus the genesis
# patches of docs/historical/leios-spin-up-dijkstra.sh. Every value comes
# from the spec; the job's defaults are spec fields now.
#
# Output, in the layout cardano-parts secrets and colmena expect:
#   <root>/genesis/envs/<env>/{bootstrap-pool,delegate-keys,genesis-keys,cc-keys,utxo-keys}
#   <root>/genesis/rundir/{node-config.json,topology.json,*-genesis.json}
use tools.nu
use diff.nu
use pools.nu

const GENESIS = [byron shelley alonzo conway dijkstra]

export def generate [spec: record, root: path]: nothing -> nothing {
  let out = $root | path join genesis
  if ($out | path exists) {
    error make {msg: $"($out) exists; genesis is generated once per respin"}
  }
  let cli = tools cli $spec
  let template = tools flake-path $spec.pins.template | path join cardano-lib testnet-template
  let dijkstra = tools flake-path $spec.pins.dijkstra_genesis.flake | path join $spec.pins.dijkstra_genesis.path
  let raw = $root | path join genesis-raw
  let env_dir = $out | path join envs $spec.env
  let rundir = $out | path join rundir
  let g = $spec.genesis
  let magic = $spec.network_magic | into string

  mkdir $root
  (tools exec $cli $g.start_era genesis create-testnet-data
    --genesis-keys ($g.genesis_delegate_count | into string)
    --pools 1
    --stake-delegators 1
    --utxo-keys 1
    --committee-keys ($spec.governance.cc_count | into string)
    --total-supply ($g.supply.max | into string)
    --delegated-supply ($g.supply.bootstrap_delegated | into string)
    --testnet-magic $magic
    --spec-shelley ($template | path join shelley.json)
    --spec-alonzo ($template | path join alonzo.json)
    --spec-conway ($template | path join conway.json)
    --start-time $g.start_time
    --out-dir $raw) | ignore

  mkdir $env_dir $rundir
  move-keys $spec $raw $env_dir
  addresses $cli $magic $env_dir
  bulk-creds $spec $env_dir

  let at = {|name| $raw | path join $"($name)-genesis.json" }
  open (do $at byron) | patch-byron $spec | save-json ($rundir | path join byron-genesis.json)
  let rich = tools exec $cli latest address info --address (open --raw ($env_dir | path join utxo-keys rich-utxo.addr) | str trim) | from json | get base16
  open (do $at shelley) | patch-shelley $spec $rich | save-json ($rundir | path join shelley-genesis.json)
  open (do $at alonzo) | patch-alonzo $spec | save-json ($rundir | path join alonzo-genesis.json)
  open (do $at conway) | patch-conway $spec | save-json ($rundir | path join conway-genesis.json)
  open $dijkstra | merge deep $g.overrides.dijkstra | save-json ($rundir | path join dijkstra-genesis.json)
  open ($template | path join topology-empty-p2p.json) | save-json ($rundir | path join topology.json)
  open ($template | path join config.json)
  | node-config $spec
  | merge (hashes $cli $rundir)
  | save-json ($rundir | path join node-config.json)

  # The cli writes a dijkstra genesis too; pins.dijkstra_genesis replaces it.
  for f in $GENESIS { rm (do $at $f) }
  leftovers $raw
}

# Holds after run, and on any later rerun of the checks.
export def check [spec: record, root: path]: nothing -> nothing {
  let rundir = $root | path join genesis rundir
  let cli = tools cli $spec
  let config = open ($rundir | path join node-config.json)
  let actual = hashes $cli $rundir
  for key in ($actual | columns) {
    if ($config | get $key) != ($actual | get $key) {
      error make {msg: $"node-config ($key) is ($config | get $key), the file hashes to ($actual | get $key)"}
    }
  }
  let shelley = open ($rundir | path join shelley-genesis.json)
  let expect = {
    systemStart: $spec.genesis.start_time
    epochLength: $spec.derived.epoch_length_slots
    securityParam: $spec.genesis.security_param
    networkMagic: $spec.network_magic
  }
  for key in ($expect | columns) {
    if ($shelley | get $key) != ($expect | get $key) {
      error make {msg: $"shelley-genesis ($key) is ($shelley | get $key), the spec says ($expect | get $key)"}
    }
  }
  let rich_addr = open --raw ($root | path join genesis envs $spec.env utxo-keys rich-utxo.addr) | str trim
  let rich = tools exec $cli latest address info --address $rich_addr | from json | get base16
  let funded = $shelley.extraConfig.initialFunds.data | get --optional $rich
  if $funded != $spec.genesis.supply.rich_utxo {
    error make {msg: $"shelley-genesis funds the rich utxo key with ($funded), the spec says ($spec.genesis.supply.rich_utxo)"}
  }
}

# The node config the network runs, from pins.deployed: iohk-nix
# cardanoLib.environments.<env>.nodeConfig, with *GenesisFile store paths.
export def deployed-config [spec: record]: nothing -> record {
  let d = $spec.pins.deployed?
  if $d == null { error make {msg: $"($spec.label) has no pins.deployed"} }
  # nix eval names the source's store path without copying it there.
  tools flake-path $d.flake | ignore
  let expr = $"let f = builtins.getFlake \"($d.flake)\"; p = import f.inputs.nixpkgs { system = builtins.currentSystem; overlays = [ f.overlays.cardano-lib ]; }; in p.cardanoLib.environments.($d.env).nodeConfig"
  let result = ^nix eval --impure --json --expr $expr | complete
  if $result.exit_code != 0 {
    error make {msg: $"evaluating ($d.flake) cardanoLib.environments.($d.env).nodeConfig failed:\n($result.stderr)"}
  }
  $result.stdout | from json
}

# How the generated genesis files and node config differ from the deployed
# ones, empty when the respin reproduces them. `before` is deployed. Keys are
# random per run, so key-derived fields count by shape and amounts only; of
# the node config, only the keys the spec decides are compared.
export def diff-deployed [spec: record, root: path]: nothing -> table<file: string, change: string, field: string, before: any, after: any> {
  let rundir = $root | path join genesis rundir
  let config = deployed-config $spec
  let genesis = $GENESIS | each {|name|
    let file = $"($name)-genesis.json"
    let want = open ($config | get $"($name | str capitalize)GenesisFile") | mask $name
    let got = open ($rundir | path join $file) | mask $name
    diff values $want $got | insert file $file
  } | flatten
  let generated = open ($rundir | path join node-config.json)
  let decided = $spec.node_config_overrides | diff leaves [] | get segments | append $spec.derived.node_config_compared
  let pick = {|r| $decided | each {|p| [($p | str join .) ($r | get --optional ($p | into cell-path))] } | into record }
  let node = diff values (do $pick $config) (do $pick $generated) | insert file node-config.json
  $genesis | append $node | select file change field before after
}

# Replace key-derived maps by what the spec decides: how many entries, and
# the amounts or terms they carry. Ex units in the cli's memory/steps
# spelling; exUnitsMem/exUnitsSteps parse to the same limits.
def mask [name: string]: record -> record {
  let g = $in | spell-ex-units
  match $name {
    byron => {
      $g | update bootStakeholders {|r| $r.bootStakeholders | columns | length }
      | update heavyDelegation {|r| $r.heavyDelegation | columns | length }
    }
    shelley => {
      $g | update genDelegs {|r| $r.genDelegs | columns | length }
      | update extraConfig.initialFunds.data {|r| $r.extraConfig.initialFunds.data | values | sort }
      | update extraConfig.stakeCredentials.data {|r| $r.extraConfig.stakeCredentials.data | columns | length }
      | update extraConfig.stakePools.data {|r|
        $r.extraConfig.stakePools.data | values | each { reject poolId vrf accountAddress }
      }
    }
    conway => { $g | update committee.members {|r| $r.committee.members | values | sort } }
    _ => $g
  }
}

def spell-ex-units []: record -> record {
  let g = $in
  ["maxBlockExUnits" "maxTxExUnits"] | reduce --fold $g {|key, acc|
    let units = $acc | get --optional $key
    if $units != null and ($units | get --optional exUnitsMem) != null {
      $acc | update $key {memory: $units.exUnitsMem, steps: $units.exUnitsSteps}
    } else { $acc }
  }
}

def patch-byron [spec: record]: record -> record {
  merge deep {
    blockVersionData: {slotDuration: ($spec.derived.byron_slot_duration_ms | into string)}
    protocolConsts: {k: $spec.genesis.security_param}
  }
  | update nonAvvmBalances {}
}

# `rich`: the rich utxo key address in base16, a key of extraConfig.initialFunds.data
# (cli 11.1+), which the cli funded alongside the bootstrap delegator.
def patch-shelley [spec: record, rich: string]: record -> record {
  let g = $spec.genesis
  let shelley = $in
  if $rich not-in ($shelley.extraConfig.initialFunds.data | columns) {
    error make {msg: $"the rich utxo address ($rich) has no initial funds in the generated shelley genesis"}
  }
  # The cli writes blsKey null on the bootstrap pool in every era; only
  # dijkstra has BLS keys, and the deployed rc-2026w49 Conway genesis has none.
  let pools = $shelley.extraConfig.stakePools.data
  let pools = if (pools bls $spec) { $pools } else { $pools | items {|id, p| [$id ($p | reject --optional blsKey)] } | into record }
  $shelley
  | update extraConfig.stakePools.data $pools
  | update extraConfig.initialFunds.data {|s| $s.extraConfig.initialFunds.data | update $rich $g.supply.rich_utxo }
  | merge deep {
    activeSlotsCoeff: $g.active_slot_coeff
    epochLength: $spec.derived.epoch_length_slots
    securityParam: $g.security_param
    slotLength: ($g.slot_length_ms / 1000)
    protocolParams: {protocolVersion: $g.protocol_version}
  }
  | merge deep $g.overrides.shelley
}

def patch-alonzo [spec: record]: record -> record {
  $in | merge deep $spec.genesis.overrides.alonzo
  | merge deep {extraConfig: {costModels: (open (tools repo-path $spec.cost_models.file))}}
}

def patch-conway [spec: record]: record -> record {
  let gov = $spec.governance
  let term = $gov.committee.max_term_epochs
  $in
  | update committee.members {|c| $c.committee.members | items {|k, v| [$k $term] } | into record }
  | merge deep {
    committee: {threshold: $gov.committee.threshold}
    committeeMaxTermLength: $term
    committeeMinSize: $gov.committee.min_size
    constitution: {
      anchor: {dataHash: $gov.constitution.anchor_hash, url: $gov.constitution.anchor_url}
      script: $gov.constitution.script_hash
    }
    govActionLifetime: $spec.derived.gov_action_lifetime_epochs
    govActionDeposit: $gov.gov_action_deposit
    dRepDeposit: $gov.drep_deposit
  }
  | merge deep $spec.genesis.overrides.conway
}

def node-config [spec: record]: record -> record {
  $in
  | merge $spec.derived.node_config_forks
  | merge deep {LedgerDB: {Snapshots: {SnapshotInterval: $spec.derived.snapshot_interval}}}
  | merge deep $spec.node_config_overrides
}

def hashes [cli: path, rundir: path]: nothing -> record {
  let file = {|name| $rundir | path join $"($name)-genesis.json" }
  $GENESIS | each {|name|
    let hash = match $name {
      byron => { tools exec $cli byron genesis print-genesis-hash --genesis-json (do $file $name) }
      _ => { tools exec $cli latest genesis hash --genesis (do $file $name) }
    }
    [$"($name | str capitalize)GenesisHash" ($hash | str trim)]
  } | into record
}

# create-testnet-data writes numbered subdirs; cardano-parts secrets use flat
# create-cardano style names.
def move-keys [spec: record, raw: path, env_dir: path]: nothing -> nothing {
  let n = $spec.genesis.genesis_delegate_count
  let at = {|...p| $raw | path join ...$p }

  let boot = $env_dir | path join bootstrap-pool
  mkdir $boot
  ls (do $at pools-keys pool1) | where name !~ '/byron-[^/]*$' | each {|f| mv $f.name $boot } | ignore
  ls (do $at stake-delegators delegator1) | each {|f| mv $f.name $boot } | ignore

  let gk = $env_dir | path join genesis-keys
  let dk = $env_dir | path join delegate-keys
  mkdir $gk $dk
  for i in 0..<$n {
    let id = $i | fill --alignment right --character '0' --width 3
    let src = do $at genesis-keys $"genesis($i + 1)"
    mv ($src | path join key.skey) ($gk | path join $"shelley.($id).skey")
    mv ($src | path join key.vkey) ($gk | path join $"shelley.($id).vkey")
    let d = do $at delegate-keys $"delegate($i + 1)"
    [
      [kes.skey kes.skey] [kes.vkey kes.vkey] [key.skey skey] [key.vkey vkey]
      [opcert.cert opcert.json] [opcert.counter counter.json] [vrf.skey vrf.skey] [vrf.vkey vrf.vkey]
    ] | each {|p| mv ($d | path join $p.0) ($dk | path join $"shelley.($id).($p.1)") } | ignore
  }
  mv (do $at byron-gen-command genesis-keys.000.key) ($gk | path join byron.000.key)

  let cc = $env_dir | path join cc-keys
  mkdir $cc
  for i in 1..$spec.governance.cc_count {
    let src = do $at cc-keys $"cc($i)"
    for role in [cold hot] {
      for ext in [skey vkey] {
        mv ($src | path join $"cc.($role).($ext)") ($cc | path join $"cc-($i)-($role).($ext)")
      }
    }
  }

  let utxo = $env_dir | path join utxo-keys
  mkdir $utxo
  mv (do $at utxo-keys utxo1 utxo.skey) ($utxo | path join rich-utxo.skey)
  mv (do $at utxo-keys utxo1 utxo.vkey) ($utxo | path join rich-utxo.vkey)
}

def addresses [cli: path, magic: string, env_dir: path]: nothing -> nothing {
  let boot = {|f| $env_dir | path join bootstrap-pool $f }
  tools exec $cli latest address build --payment-verification-key-file (do $boot payment.vkey) --staking-verification-key-file (do $boot staking.vkey) --testnet-magic $magic
  | save (do $boot payment.addr)
  tools exec $cli latest stake-address build --staking-verification-key-file (do $boot staking.vkey) --testnet-magic $magic
  | save (do $boot staking.addr)
  tools exec $cli latest stake-address build --staking-verification-key-file (do $boot staking-reward.vkey) --testnet-magic $magic
  | save (do $boot staking-reward.addr)
  let rich = $env_dir | path join utxo-keys
  tools exec $cli latest address build --payment-verification-key-file ($rich | path join rich-utxo.vkey) --testnet-magic $magic
  | save ($rich | path join rich-utxo.addr)
}

# Node bulk credentials: per node [opcert, vrf skey, kes skey] envelopes.
def bulk-creds [spec: record, env_dir: path]: nothing -> nothing {
  let boot = $env_dir | path join bootstrap-pool
  [([opcert.cert vrf.skey kes.skey] | each {|f| open --raw ($boot | path join $f) | from json })]
  | to json | save ($boot | path join bulk.creds.bootstrap.json)

  let dk = $env_dir | path join delegate-keys
  0..<$spec.genesis.genesis_delegate_count | each {|i|
    let id = $i | fill --alignment right --character '0' --width 3
    [opcert.json vrf.skey kes.skey] | each {|f| open --raw ($dk | path join $"shelley.($id).($f)") | from json }
  }
  | to json | save ($dk | path join bulk.creds.bft.json)
}

# Anything create-testnet-data wrote that the layout does not place is a cli
# change to look at, not something to drop silently.
def leftovers [raw: path]: nothing -> nothing {
  let known = ['byron\.genesis\.spec\.json$' '\.md$' 'pools-keys/pool1/byron-']
  let left = glob $"($raw)/**/*" --no-dir | where {|f| not ($known | any {|k| $f =~ $k }) }
  if ($left | is-not-empty) {
    error make {msg: $"create-testnet-data wrote files the layout does not place:\n($left | str join "\n")"}
  }
  rm -r $raw
}

# Sorted keys, two space indent: the format of the committed genesis files.
def save-json [file: path]: any -> nothing {
  sort-keys | to json --indent 2 | save $file
}

def sort-keys []: any -> any {
  let value = $in
  match ($value | describe | str replace --regex '<.*' '') {
    record => { $value | items {|k, v| [$k ($v | sort-keys)] } | sort-by {|p| $p.0 } | into record }
    list | table => { $value | each { sort-keys } }
    _ => $value
  }
}
