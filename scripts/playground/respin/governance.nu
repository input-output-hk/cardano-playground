# Step: hand the chain to the backbone in one tx. Retire the bootstrap pool,
# authorize the constitutional committee's hot keys, and register drep-0
# with its voting power, delegated to a backbone pool.
#
# Port of job-retire-bootstrap-pool, job-register-cc and job-register-drep.
# Deposits come from the node's protocol parameters (the drep job defaulted
# its deposit to 0), and the bootstrap pool retires at the next epoch.
#
# New files, in the layout of secrets/envs/<env>/drep:
#   <root>/genesis/envs/<env>/drep/{pay,stake,drep}-0.{skey,vkey,hash}, drep-0.{addr,id}, stake-0.addr
use tools.nu
use node.nu
use tx.nu

const DREP = 0

# A drep-0 file by key name and extension, e.g. `drep-file $spec $root stake addr`.
export def drep-file [spec: record, root: path, name: string, ext: string]: nothing -> path {
  $root | path join genesis envs $spec.env drep $"($name)-($DREP).($ext)"
}

# The pool drep-0's stake delegates to.
export def drep-pool [spec: record]: nothing -> record {
  $spec.pools | where name == $spec.governance.drep.delegate_to_pool | first
}

export def submit [spec: record, root: path]: nothing -> string {
  let cli = tools cli $spec
  let era = $spec.genesis.start_era
  let magic = $spec.network_magic | into string
  let pp = tx pparams $spec $root
  let tip = node tip $spec $root
  let env_dir = $root | path join genesis envs $spec.env
  let certs = $root | path join txs governance-certs
  mkdir $certs
  let cert = {|name| $certs | path join $"($name).cert" }

  # Bootstrap pool: retire it and sweep its delegator UTxO into the change.
  let boot = {|f| $env_dir | path join bootstrap-pool $f }
  (tools exec $cli $era stake-pool deregistration-certificate
    --cold-verification-key-file (do $boot cold.vkey)
    --epoch ($tip.epoch + 1 | into string)
    --out-file (do $cert bootstrap-retirement)) | ignore
  let boot_ins = tx query $spec $root utxo --address (open --raw (do $boot payment.addr) | str trim) | columns

  # Constitutional committee: authorize each member's hot key.
  let cc = 1..$spec.governance.cc_count | each {|i|
    let k = {|role, ext| $env_dir | path join cc-keys $"cc-($i)-($role).($ext)" }
    (tools exec $cli $era governance committee create-hot-key-authorization-certificate
      --cold-verification-key-file (do $k cold vkey)
      --hot-verification-key-file (do $k hot vkey)
      --out-file (do $cert $"cc-($i)-hot-authorization")) | ignore
    {cert: (do $cert $"cc-($i)-hot-authorization"), key: (do $k cold skey)}
  }

  # drep-0: keys, registration, voting power, vote and stake delegation.
  let drep = drep-keys $cli $magic ($env_dir | path join drep)
  let pool = drep-pool $spec
  let pool_id = open --raw ($root | path join groups $pool.group no-deploy $"($pool.name)-pool.id") | str trim
  (tools exec $cli $era stake-address registration-certificate
    --stake-verification-key-file $drep.stake_vkey
    --key-reg-deposit-amt ($pp.stakeAddressDeposit | into string)
    --out-file (do $cert drep-stake-registration)) | ignore
  (tools exec $cli $era governance drep registration-certificate
    --drep-verification-key-file $drep.drep_vkey
    --key-reg-deposit-amt ($pp.dRepDeposit | into string)
    --out-file (do $cert drep-registration)) | ignore
  (tools exec $cli $era stake-address vote-delegation-certificate
    --stake-verification-key-file $drep.stake_vkey
    --drep-verification-key-file $drep.drep_vkey
    --out-file (do $cert drep-vote-delegation)) | ignore
  (tools exec $cli $era stake-address stake-delegation-certificate
    --stake-verification-key-file $drep.stake_vkey
    --stake-pool-id $pool_id
    --out-file (do $cert drep-stake-delegation)) | ignore

  let txid = tx submit $spec $root governance {
    certs: (
      [(do $cert bootstrap-retirement)]
      | append ($cc | get cert)
      | append [
        (do $cert drep-stake-registration) (do $cert drep-registration)
        (do $cert drep-vote-delegation) (do $cert drep-stake-delegation)
      ]
    )
    keys: ([(do $boot cold.skey) (do $boot payment.skey)] | append ($cc | get key) | append [$drep.stake_skey $drep.drep_skey])
    outs: [$"($drep.addr)+($spec.governance.drep.voting_power)"]
    ins: ([(tx rich-largest $spec $root)] | append $boot_ins)
    proposals: []
    votes: []
  }
  $txid
}

# Submit every action due by the current epoch, then the votes its kind
# needs, each in one tx. Rerunnable: txs submitted before are not rebuilt. drep-0's stake key takes the deposit
# back. Returns the submitted actions' ids.
export def actions [spec: record, root: path]: nothing -> list<string> {
  let tip = node tip $spec $root
  $spec.governance.actions | enumerate | where {|a| $a.item.submit_epoch <= $tip.epoch } | each {|a|
    let name = $"action-($a.index)-($a.item.kind)"
    let voters = match $a.item.kind {
      create-constitution => [cc drep]
      _ => { error make {msg: $"($a.item.kind) actions have no automation yet"} }
    }
    let id = propose $spec $root $name $a.item
    tx wait-included $spec $root [$id] 10min
    # In the chain before anything stops the node: synthesized blocks leave
    # the mempool behind.
    tx wait-included $spec $root [(vote $spec $root $"($name)-votes" $id $voters)] 10min
    $id
  }
}

def propose [spec: record, root: path, name: string, action: record]: nothing -> string {
  let cli = tools cli $spec
  let era = $spec.genesis.start_era
  let dir = $root | path join txs $"($name)-files"
  mkdir $dir
  let file = $dir | path join action.proposal
  let c = $action.constitution
  (tools exec $cli $era governance action create-constitution --testnet
    --governance-action-deposit ((tx pparams $spec $root).govActionDeposit | into string)
    --deposit-return-stake-verification-key-file ($root | path join genesis envs $spec.env drep $"stake-($DREP).vkey")
    --anchor-url $action.proposal_anchor.url
    --anchor-data-hash $action.proposal_anchor.hash
    --constitution-url $c.anchor_url
    --constitution-hash $c.anchor_hash
    --constitution-script-hash $c.script_hash
    --out-file $file) | ignore
  tx submit $spec $root $name {ins: [(tx rich-largest $spec $root)], outs: [], certs: [], keys: [], proposals: [$file], votes: []}
}

# Yes votes on action `id`#0 from every committee member's hot key and drep-0.
def vote [spec: record, root: path, name: string, id: string, voters: list<string>]: nothing -> string {
  let cli = tools cli $spec
  let era = $spec.genesis.start_era
  let env_dir = $root | path join genesis envs $spec.env
  let dir = $root | path join txs $"($name)-files"
  mkdir $dir
  let ballots = $voters | each {|v|
    match $v {
      cc => { 1..$spec.governance.cc_count | each {|i| {flag: --cc-hot-verification-key-file, key: ($env_dir | path join cc-keys $"cc-($i)-hot"), file: $"cc-($i)"} } }
      drep => { [{flag: --drep-verification-key-file, key: ($env_dir | path join drep $"drep-($DREP)"), file: $"drep-($DREP)"}] }
    }
  } | flatten
  let votes = $ballots | each {|b|
    let out = $dir | path join $"($b.file).vote"
    (tools exec $cli $era governance vote create --yes
      --governance-action-tx-id $id --governance-action-index 0
      $b.flag $"($b.key).vkey" --out-file $out) | ignore
    $out
  }
  tx submit $spec $root $name {
    ins: [(tx rich-largest $spec $root)], outs: [], certs: [], proposals: []
    keys: ($ballots | each {|b| $"($b.key).skey" })
    votes: $votes
  }
}

# Keys made once: a retried `govern` reuses them, since the chain may already
# know them and hold the voting power at their address.
def drep-keys [cli: path, magic: string, dir: path]: nothing -> record {
  let f = {|name| $dir | path join $"($name)-($DREP)" }
  let keys = {
    addr: (do $f drep | $"($in).addr")
    stake_vkey: $"(do $f stake).vkey"
    stake_skey: $"(do $f stake).skey"
    drep_vkey: $"(do $f drep).vkey"
    drep_skey: $"(do $f drep).skey"
  }
  if ($dir | path exists) {
    let missing = $keys | values | where {|p| not ($p | path exists) }
    if ($missing | is-not-empty) { error make {msg: $"($dir) exists but lacks ($missing | str join ', ')"} }
    return ($keys | update addr {|k| open --raw $k.addr | str trim })
  }
  mkdir $dir
  tools exec $cli latest address key-gen --verification-key-file $"(do $f pay).vkey" --signing-key-file $"(do $f pay).skey" | ignore
  tools exec $cli latest stake-address key-gen --verification-key-file $"(do $f stake).vkey" --signing-key-file $"(do $f stake).skey" | ignore
  tools exec $cli latest governance drep key-gen --verification-key-file $"(do $f drep).vkey" --signing-key-file $"(do $f drep).skey" | ignore
  let addr = tools exec $cli latest address build --testnet-magic $magic --payment-verification-key-file $"(do $f pay).vkey" --stake-verification-key-file $"(do $f stake).vkey" | str trim
  $addr | save $"(do $f drep).addr"
  tools exec $cli latest stake-address build --testnet-magic $magic --stake-verification-key-file $"(do $f stake).vkey" --out-file $"(do $f stake).addr" | ignore
  for name in [pay stake drep] {
    tools exec $cli latest address key-hash --payment-verification-key-file $"(do $f $name).vkey" --out-file $"(do $f $name).hash" | ignore
  }
  tools exec $cli latest governance drep id --drep-verification-key-file $"(do $f drep).vkey" --out-file $"(do $f drep).id" | ignore
  $keys | update addr $addr
}
