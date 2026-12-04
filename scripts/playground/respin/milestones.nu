# The developers' intent, checked against the chain: every milestone whose
# epoch the chain has reached runs its check.
#
# A check returns what does not hold yet, empty when it all holds. Anything
# that keeps it from looking, a missing file or a failing query, is an error
# and propagates.
use tools.nu
use node.nu
use pools.nu
use tx.nu
use governance.nu

export def run-due [spec: record, root: path]: nothing -> table<epoch: int, check: string, result: string, reason: string> {
  let tip = node tip $spec $root
  $spec.milestones | where epoch <= $tip.epoch | each {|m|
    let unmet = match $m.check {
      pools-registered => { pools check-registered $spec $root }
      bootstrap-pool-retired => { bootstrap-retired $spec $root }
      cc-hot-keys-authorized => { cc-authorized $spec $root }
      drep-registered => { drep-registered $spec $root }
      cost-models-match => { cost-models $spec $root }
      constitution-enacted => { constitution-enacted $spec $root }
      bls-keys-in-committee => { bls-in-distribution $spec $root }
      eb-certified => { eb-certified $spec $root $m.epoch }
      _ => { error make {msg: $"milestone check ($m.check) has no runner"} }
    }
    let result = if ($unmet | is-empty) { "holds" } else { $"FAILS: ($unmet | str join '; ')" }
    {epoch: $m.epoch, check: $m.check, result: $result, reason: $m.reason}
  }
}

# What `respin govern` waits for.
export def check-governance [spec: record, root: path]: nothing -> list<string> {
  bootstrap-retired $spec $root | append (cc-authorized $spec $root) | append (drep-registered $spec $root)
}

def pool-id [spec: record, root: path, pool: record, format: string]: nothing -> string {
  let cold = $root | path join groups $pool.group no-deploy $"($pool.name)-cold.vkey"
  tools exec (tools cli $spec) latest stake-pool id --cold-verification-key-file $cold $"--output-($format)" | str trim
}

# The bootstrap pool is retiring, or already retired.
def bootstrap-retired [spec: record, root: path]: nothing -> list<string> {
  let cold = $root | path join genesis envs $spec.env bootstrap-pool cold.vkey
  let id = tools exec (tools cli $spec) latest stake-pool id --cold-verification-key-file $cold --output-hex | str trim
  let pstate = tx query $spec $root ledger-state | get stateBefore.esLState.delegationState.pstate
  if $id in ($pstate.stakePools | columns) and $id not-in ($pstate.retiring | columns) {
    [$"bootstrap pool ($id) is registered and not retiring"]
  } else { [] }
}

# Every committee member's cold key has the generated hot key authorized,
# the one `respin actions` votes with.
def cc-authorized [spec: record, root: path]: nothing -> list<string> {
  let cli = tools cli $spec
  let members = tx query $spec $root committee-state | get committee
  let hash = {|i, role| tools exec $cli latest governance committee key-hash --verification-key-file ($root | path join genesis envs $spec.env cc-keys $"cc-($i)-($role).vkey") | str trim }
  1..$spec.governance.cc_count | each {|i|
    let hot = do $hash $i hot
    let status = $members | get --optional $"keyHash-(do $hash $i cold)" | get --optional hotCredsAuthStatus
    if ($status | get --optional tag) != MemberAuthorized or ($status | get --optional contents.keyHash) != $hot {
      $"CC member ($i) hot key status is ($status | to nuon), want MemberAuthorized for ($hot)"
    }
  } | compact
}

# drep-0 is registered, its stake votes through it and delegates to the pool
# the spec names.
def drep-registered [spec: record, root: path]: nothing -> list<string> {
  let hash = open --raw (governance drep-file $spec $root drep hash) | str trim
  if (tx query $spec $root drep-state --drep-key-hash $hash | is-empty) {
    return [$"drep-0 ($hash) is not registered"]
  }
  let info = tx query $spec $root stake-address-info --address (open --raw (governance drep-file $spec $root stake addr) | str trim)
  | get --optional 0
  let pool = governance drep-pool $spec
  let pool_id = pool-id $spec $root $pool bech32
  [
    (if ($info | get --optional voteDelegation.keyHash) != $hash { $"drep-0 stake votes through ($info | get --optional voteDelegation | to nuon), not drep-0" })
    (if ($info | get --optional stakeDelegation.stakePoolBech32) != $pool_id { $"drep-0 stake delegates to ($info | get --optional stakeDelegation | to nuon), not ($pool.name)" })
  ] | compact
}

# Every pool is in the stake distribution the current epoch votes with, with
# its BLS key. `query leios-committee` needs a node-to-client version the
# rc-2026w49 node does not offer, so this reads the ledger state.
def bls-in-distribution [spec: record, root: path]: nothing -> list<string> {
  let distr = tx query $spec $root ledger-state | get stakeDistrib.unPoolDistr
  $spec.pools | each {|pool|
    let entry = $distr | get --optional (pool-id $spec $root $pool hex)
    if $entry == null {
      $"($pool.name) has no stake in the current distribution"
    } else if ($entry | get --optional individualPoolStakeBls) == null {
      $"($pool.name) has no BLS key in the current distribution"
    }
  } | compact
}

# Certification follows the load by an EB, its votes and the next block.
const CERTIFY_WAIT = 5min

# The local node certified an endorser block at or after the start of
# `epoch`, read from its log: the clock in the log is the node's faked one.
# Waits up to CERTIFY_WAIT for one.
def eb-certified [spec: record, root: path, epoch: int]: nothing -> list<string> {
  let since = ($spec.genesis.start_time | into datetime) + ($epoch * $spec.derived.epoch_length_s * 1sec)
  let log = $root | path join genesis rundir node.log
  let deadline = (date now) + $CERTIFY_WAIT
  while (certified-since $log $since | is-empty) {
    if (date now) > $deadline {
      return [$"no endorser block certified since epoch ($epoch) began at ($since | format date '%+'), waited ($CERTIFY_WAIT); certification needs more tx load than one block holds"]
    }
    sleep 5sec
  }
  []
}

def certified-since [log: path, since: datetime]: nothing -> list<datetime> {
  open --raw $log | lines | where $it =~ "Consensus.LeiosKernel.Certified"
  | parse --regex '\[(?<at>\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)'
  | each {|r| $"($r.at)Z" | into datetime } | where $it >= $since
}

# The constitution in effect is the create-constitution action's, or the
# genesis one when there is none; the spec allows one action at most.
def constitution-enacted [spec: record, root: path]: nothing -> list<string> {
  let g = $spec.governance.constitution
  let updates = $spec.governance.actions | where kind == create-constitution
  let want = if ($updates | is-empty) {
    {anchor_url: $g.anchor_url, anchor_hash: $g.anchor_hash, script_hash: $g.script_hash}
  } else {
    $updates | first | get constitution
  }
  let live = tx query $spec $root constitution
  let got = {anchor_url: $live.anchor.url, anchor_hash: $live.anchor.dataHash, script_hash: $live.script}
  if $got != $want { [$"constitution in effect is ($got | to nuon), the spec says ($want | to nuon)"] } else { [] }
}

# The cost models in effect equal the spec's cost model file, model by model.
def cost-models [spec: record, root: path]: nothing -> list<string> {
  let live = tx query $spec $root protocol-parameters | get costModels
  let want = open (tools repo-path $spec.cost_models.file)
  $want | columns | where {|model| ($live | get --optional $model) != ($want | get $model) }
  | each {|model| $"($model) in effect differs from ($spec.cost_models.file)" }
}
