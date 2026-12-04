#!/usr/bin/env nu
# Respin tooling. The spec lives in Nickel; see respin.ncl.
#
#   nu scripts/playground/respin/respin.nu plan scripts/playground/respin/leios-w49.ncl \
#     --against scripts/playground/respin/leios-w42.ncl
use std/log
use spec.nu
use plan.nu
use drift.nu
use genesis.nu
use pools.nu
use node.nu
use tools.nu
use tx.nu
use checks.nu
use milestones.nu
use governance.nu
use funding.nu

def main [] {
  help main
}

# Everything a reviewer signs off on before a respin: derived values, the
# milestone timeline in UTC and, with --against, every field that changed
# since another respin together with that field's documentation.
def "main plan" [
  file: path # Respin spec to review
  --against: path # Earlier respin spec to diff against
]: nothing -> nothing {
  let s = spec load $file
  print $"(ansi attr_bold)($s.label)(ansi reset) ($s.env), magic ($s.network_magic)"
  print ($s.pins | transpose pin rev | table --index false)
  print ($s.derived | transpose value derived | table --index false)
  print (plan timeline $s | table --index false)

  if $against != null {
    let changes = plan changes $against $file
    print $"(ansi attr_bold)($changes | get items | flatten | length) changes since ((spec load $against).label)(ansi reset)"
    for g in $changes {
      print $"\n(ansi attr_bold)($g.field_path)(ansi reset) ($g.contracts | str join ', ')"
      if $g.doc != null { print $"  ($g.doc)" }
      print ($g.items | table --index false)
    }
  }
}

# Generate genesis files, node config and network keys, then check them.
def "main genesis" [
  file: path # Respin spec
  --root: path # Working directory; workbench/<label> when omitted
]: nothing -> nothing {
  let s = spec load $file
  let r = root-of $s $root
  genesis generate $s $r
  genesis check $s $r
  log info $"genesis for ($s.label) in ($r | path join genesis)"
}

# Create the backbone pools' keys, after genesis.
def "main pool-keys" [
  file: path # Respin spec
  --root: path # Working directory; workbench/<label> when omitted
]: nothing -> nothing {
  let s = spec load $file
  let r = root-of $s $root
  pools create-keys $s $r
  pools check-keys $s $r
  log info $"pool keys for ($s.label) in ($r | path join groups)"
}

# Run the local node with its clock at --at (UTC). With --via it opens in a
# new tmux window, zellij pane or herdr tab and returns once it answers.
def "main node" [
  file: path # Respin spec
  --at: datetime # Wall clock the node starts at
  --via: string@[tmux zellij herdr] # Run detached in this multiplexer
  --root: path # Working directory; workbench/<label> when omitted
]: nothing -> nothing {
  if $at == null { error make {msg: "--at is required: the wall clock the node starts at"} }
  let s = spec load $file
  start-node $s (root-of $s $root) $file $at $via
}

# Run the node in this process, or detached --via a multiplexer and wait
# until it answers.
def start-node [s: record, r: path, file: path, at: datetime, via: oneof<string, nothing>]: nothing -> nothing {
  if $via == null {
    node start $s $r $at
  } else {
    let command = [nu $env.CURRENT_FILE node ($file | path expand) --at ($at | format date "%+") --root $r]
    node launch $via $"($s.label)-node" $r $command
    let tip = node wait-ready $s $r 5min
    log info $"node answers: epoch ($tip.epoch), slot ($tip.slot? | default origin)"
  }
}

# Stop the node of this respin, wherever it was started.
def "main stop-node" [
  file: path # Respin spec
  --root: path # Working directory; workbench/<label> when omitted
]: nothing -> nothing {
  let s = spec load $file
  node stop (root-of $s $root) 2min
}

# Move the chain to `lead` before the start of epoch --to: read the tip,
# stop the node, synthesize the slots in between, and start the node again
# with its clock at the new tip. Replaces the runbook's
# `synth-slots $((slotsToEpochEnd - 60))` and the `date -d` arithmetic.
def "main advance" [
  file: path # Respin spec
  --to: int # Epoch to stop just before
  --until: datetime # Or: the wall clock to stop at, e.g. the handover time
  --lead: duration = 60sec # How long before the epoch boundary or --until to stop
  --via: string@[tmux zellij herdr] # Restart the node detached in this multiplexer
  --root: path # Working directory; workbench/<label> when omitted
]: nothing -> nothing {
  let s = spec load $file
  let r = root-of $s $root
  let slot = $s.genesis.slot_length_ms * 1ms
  if ($lead mod $slot) != 0sec { error make {msg: $"--lead ($lead) is not a whole number of ($slot) slots"} }
  let lead_slots = $lead / $slot | into int
  let start = $s.genesis.start_time | into datetime
  let target = match [($to != null) ($until != null)] {
    [true false] => { $to * $s.derived.epoch_length_slots - $lead_slots }
    [false true] => { ($until - $start) / $slot | into int | $in - $lead_slots }
    _ => { error make {msg: "give exactly one of --to <epoch> or --until <datetime>"} }
  }
  # Synthesized blocks carry no mempool txs; stopping now would drop them.
  let mempool = tx query $s $r tx-mempool info
  if $mempool.numberOfTxs != 0 {
    error make {msg: $"($mempool.numberOfTxs) txs are still in the mempool; wait for them before advancing"}
  }
  # Read last, just before the stop, so a block forged meanwhile is counted.
  # The synthesizer appends slots after the tip; from origin there is none.
  let tip = node tip $s $r
  let current = if ($tip.slot? == null) { 0 } else { $tip.slot }
  if $target <= $current {
    error make {msg: $"the tip is at slot ($current), already past the target slot ($target)"}
  }
  node stop $r 2min
  node synth $s $r ($target - $current)
  let clock = $start + $target * $slot
  log info $"synthesized ($target - $current) slots; restarting the node at ($clock | format date '%+')"
  start-node $s $r $file $clock $via
}

# Wait until the running node's chain reaches --epoch.
def "main wait-epoch" [
  file: path # Respin spec
  --epoch: int # Epoch to wait for
  --root: path # Working directory; workbench/<label> when omitted
]: nothing -> nothing {
  if $epoch == null { error make {msg: "--epoch is required"} }
  let s = spec load $file
  let t = node wait-epoch $s (root-of $s $root) $epoch 15min
  log info $"in epoch ($t.epoch), slot ($t.slot)"
}

# Retire the bootstrap pool, authorize the CC hot keys and register drep-0,
# after the pools are registered.
def "main govern" [
  file: path # Respin spec
  --root: path # Working directory; workbench/<label> when omitted
]: nothing -> nothing {
  let s = spec load $file
  let r = root-of $s $root
  let txid = governance submit $s $r
  log info $"governance submitted: ($txid)"
  wait-for {|| milestones check-governance $s $r } 10min
  log info "bootstrap pool retiring, CC hot keys authorized, drep-0 registered"
}

# Submit the governance actions due by the current epoch and their votes,
# after `govern`.
def "main actions" [
  file: path # Respin spec
  --root: path # Working directory; workbench/<label> when omitted
]: nothing -> nothing {
  let s = spec load $file
  let ids = governance actions $s (root-of $s $root)
  log info $"($ids | length) governance actions submitted and voted: ($ids | str join ', ')"
}

# Fund the faucet and centrifuge and set up the delegation accounts, then
# wait until every target holds exactly what the spec asks for.
def "main fund" [
  file: path # Respin spec
  --root: path # Working directory; workbench/<label> when omitted
]: nothing -> nothing {
  let s = spec load $file
  let r = root-of $s $root
  funding fund $s $r
  wait-for {|| funding check $s $r } 10min
  log info "faucet, delegation UTxOs, delegation accounts and centrifuge funded"
}

# Check every milestone the chain has reached; fails if any automated check
# fails, and names the ones without automation.
def "main milestones" [
  file: path # Respin spec
  --root: path # Working directory; workbench/<label> when omitted
]: nothing -> nothing {
  let s = spec load $file
  let results = milestones run-due $s (root-of $s $root)
  print ($results | table --index false)
  let failed = $results | where result starts-with FAILS
  if ($failed | is-not-empty) {
    error make {msg: $"($failed | length) milestone checks fail: ($failed | get check | str join ', ')"}
  }
}

# Register the backbone pools on the running node and wait until the chain
# shows them registered and delegated to.
def "main register-pools" [
  file: path # Respin spec
  --root: path # Working directory; workbench/<label> when omitted
]: nothing -> nothing {
  let s = spec load $file
  let r = root-of $s $root
  checks pool-cost $s $r
  checks pool-metadata $s
  pools register $s $r
  wait-for {|| pools check-registered $s $r } 10min
  log info "pools registered and delegated"
}

# Offline checks of the spec against the repo copies of what it references,
# and which IPFS gateways serve the constitution anchor right now.
def "main check" [
  file: path # Respin spec
  ...gateways: string # IPFS gateways to try for the anchor
]: nothing -> nothing {
  let s = spec load $file
  checks constitution $s
  log info "constitution: script and anchor match their hashes and CID"
  checks pool-metadata $s
  log info "pool metadata: served copies match the repo"
  if ($gateways | is-not-empty) { print (checks served $s $gateways | table --index false) }
}

# What changed upstream since the spec's ouroboros-leios release: pins,
# release notes, changelog, commits, testnet config and cli --help. Writes
# the report as JSON for the respin-triage skill and prints a summary.
def "main drift" [
  file: path # Respin spec the next respin starts from
  --to: string # ouroboros-leios tag or commit of the next respin, e.g. rc-2026w50
  --from: string # ouroboros-leios ref the spec was made for; its pins.dijkstra_genesis when omitted
  --out: path # Where to write the report; workbench/<label>/drift-<to>.json when omitted
]: nothing -> nothing {
  if $to == null { error make {msg: "--to is required: the ouroboros-leios ref of the next respin"} }
  let s = spec load $file
  let out = if $out == null { (root-of $s null) | path join $"drift-($to).json" } else { $out | path expand }
  let r = drift report $s $to $from
  $r | to json --indent 2 | save --force $out
  print ({
    from: $"($r.from.ref) ($r.from.rev | str substring 0..<12)"
    to: $"($r.to.ref) ($r.to.rev | str substring 0..<12)"
    node: (if $r.from.node == $r.to.node { "unchanged" } else { $"($r.from.node) -> ($r.to.node)" })
    cli: $"($r.versions.cli.from) -> ($r.versions.cli.to)"
    release_notes: ($r.release != null)
    changelog_lines: ($r.changelog | length)
    leios_commits: ($r.leios_commits | length)
    node_commits: ($r.node_commits | length)
    testnet_config_changes: ($r.testnet_config | length)
    cli_commands_changed: ($r.cli_help | get command)
    synthesizer_help_changed: ($r.synthesizer_help != "")
  } | table)
  log info $"drift report in ($out)"
}

# The respin's working directory, created private: every step writes keys
# below it, and a private root keeps them unreadable from the first byte.
def root-of [s: record, root: oneof<path, nothing>]: nothing -> path {
  let r = if $root == null { tools repo-path workbench $s.label } else { $root | path expand }
  mkdir $r
  ^chmod 700 $r
  $r
}

# Poll `check`, which returns what does not hold yet, until it returns
# nothing. Its errors are not retried: they say it cannot look at all.
def wait-for [check: closure, timeout: duration]: nothing -> nothing {
  let deadline = (date now) + $timeout
  mut unmet = do $check
  while ($unmet | is-not-empty) {
    if (date now) > $deadline { error make {msg: $"not reached within ($timeout): ($unmet | str join '; ')"} }
    sleep 5sec
    $unmet = do $check
  }
}
