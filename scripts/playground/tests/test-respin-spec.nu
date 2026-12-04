#!/usr/bin/env nu
# Offline tests for the respin spec. Each case edits one line of a copy of the
# leios w49 spec and expects nickel to reject it with the given message.
use std/assert
use ../respin/spec.nu
use ../respin/plan.nu
use ../respin/diff.nu
const dir = path self ../respin

def main [] {
  let check = ^nickel test ($dir | path join respin.ncl) | complete
  assert equal $check.exit_code 0 $"nickel test respin.ncl:\n($check.stderr)"

  let w49 = spec load ($dir | path join leios-w49-dijkstra.ncl)
  assert equal $w49.derived.epoch_length_slots 21600
  assert equal $w49.pools.0.pledge 10_000_000_000_000
  let deployed = spec load ($dir | path join leios-w49.ncl)
  assert equal $deployed.genesis.start_era conway

  assert equal (plan timeline $w49 | where epoch == 2 | first) {epoch: 2, starts: "2026-12-05T00:00:00Z", checks: "bls-keys-in-committee, eb-certified"}
  let changes = plan changes ($dir | path join leios-w42.ncl) ($dir | path join leios-w49-dijkstra.ncl)
  let changed = $changes | get field_path
  for f in [label pins.node pins.template genesis.start_time node_config_overrides] {
    assert ($f in $changed) $"plan does not show ($f) as changed: ($changed | str join ', ')"
  }
  let deployed_pin = $changes | where field_path == pins.deployed.flake | first
  assert equal ($deployed_pin.items | get change) [removed]
  assert ($deployed_pin.contracts | is-not-empty) "a dropped field gets its contracts from the old spec"
  let plan = ^nu ($dir | path join respin.nu) plan ($dir | path join leios-w49.ncl) --against ($dir | path join leios-w49-dijkstra.ncl) | complete
  assert equal $plan.exit_code 0 $"respin plan:\n($plan.stderr)"

  # diff and typed-path, the plan's building blocks
  assert equal (diff values {a: {}, b: 1} {b: 1} | select change field) [{change: removed, field: a}]
  assert equal (diff values {a: [1 2]} {a: [1 3]} | get field) [a.1]
  assert equal (plan typed-path [genesis overrides shelley protocolParams minPoolCost]) genesis.overrides
  assert equal (plan typed-path [pools 0 cost]) pools

  let root = ^mktemp -d | str trim
  try {
    let cases = [
      [case file from to expect];
      [unknown leios-w49-dijkstra.ncl 'label = "rc-2026w49-dijkstra",' 'label = "rc-2026w49-dijkstra", extra = 1,' "extra field `extra`"]
      [missing leios-base.ncl 'network_magic = 164,' '' "missing definition for `network_magic`"]
      [misspelt leios-base.ncl 'drep_deposit = ada 500' 'drep_deposti = ada 500' "extra field `drep_deposti`"]
      [bare-amount leios-base.ncl 'drep_deposit = ada 500' 'drep_deposit = 500000000' "write amounts as `ada N`"]
      [fraction leios-base.ncl 'ada 10000.2' 'ada 10000.0000002' "not a positive whole number of lovelace"]
      [branch-pin leios-w49-dijkstra.ncl 'iohk-nix/941fbb414f40a76be6b943e63d143f8accabb874' 'iohk-nix/jl/node-11.2' "expected a string matching"]
      [short-hash leios-base.ncl 'c9373"' 'c937"' "expected a string matching"]
      [owned leios-base.ncl 'minFeeRefScriptCostPerByte = 15,' 'minFeeRefScriptCostPerByte = 15, govActionDeposit = 1,' "sets govActionDeposit, owned by a typed field"]
      [era-pv leios-base.ncl 'major = 12' 'major = 11' "11 is not a dijkstra protocol major"]
      [whole-epoch leios-base.ncl 'active_slot_coeff = 0.05' 'active_slot_coeff = 0.07' "not a whole number of slots"]
      [drep-pool leios-base.ncl 'delegate_to_pool = "leios1-bp-a-1"' 'delegate_to_pool = "leios9-bp-a-1"' "is not a pool"]
      [margin leios-base.ncl "margin = 1.0," "margin = 1.5," "margin must be in [0, 1]"]
      [threshold leios-base.ncl "numerator = 2, denominator = 3" "numerator = 4, denominator = 3" "threshold 4/3 is above 1"]
      [initial-funds leios-base.ncl "maxBlockBodySize = 90112 }" "maxBlockBodySize = 90112 }, extraConfig.initialFunds.data = {}" "sets extraConfig.initialFunds"]
      [check-name leios-w49-dijkstra.ncl "check = 'eb-certified" "check = 'eb-certifed" "contract broken by the value of `check`"]
      [epoch-order leios-w49-dijkstra.ncl "{ epoch = 0, check = 'pools-registered" "{ epoch = 9, check = 'pools-registered" "milestones must be in epoch order"]
      [unforced-override leios-w49-dijkstra.ncl 'label = "rc-2026w49-dijkstra",' 'label = "rc-2026w49-dijkstra", network_magic = 165,' "non mergeable terms"]
      [action-kind leios-w49.ncl "kind = 'create-constitution," "kind = 'create-treasury-withdrawal," "unknown action kind 'create-treasury-withdrawal"]
      [action-field leios-w49.ncl "submit_epoch = 0," "submit_epoch = 0, voters = 1," "extra field `voters`"]
      [two-constitutions leios-w49.ncl "    actions | force = [" "    actions | force = [
      { kind = 'create-constitution, submit_epoch = 1, proposal_anchor = { url = \"u\", hash = \"c7daaa2335feb2763766c8f7692b9bb4cc5afe1fb440673e885b1d37b96becc6\" }, constitution = { anchor_url = \"u\", anchor_hash = \"c7daaa2335feb2763766c8f7692b9bb4cc5afe1fb440673e885b1d37b96becc6\", script_hash = \"fa24fb305126805cf2164c161d852a0e7330cf988f1fe558cf7d4a64\" } }," "at most one create-constitution action"]
      [same-amounts leios-base.ncl "delegation_utxos = { count = 500, amount = ada 10 }" "delegation_utxos = { count = 500, amount = ada 10000.2 }" "delegation_utxos.amount equals faucet.amount"]
      [unique-pools leios-base.ncl "pool \"leios2\" \"b\"" "pool \"leios1\" \"a\"" "pool names must be unique"]
      [whole-epochs leios-base.ncl "action_lifetime_days = 30" "action_lifetime_days = 1.1" "not a whole number"]
      [utc leios-w49-dijkstra.ncl "2026-12-04T12:00:00Z" "2026-12-04 12:00:00" "expected a string matching"]
      [hex leios-base.ncl "anchor_hash = \"2a61" "anchor_hash = \"2A61" "expected a string matching"]
      [set-derived leios-w49-dijkstra.ncl 'label = "rc-2026w49-dijkstra",' 'label = "rc-2026w49-dijkstra", derived.snapshot_interval = 1,' "non mergeable terms"]
    ]
    for c in $cases {
      let case_dir = $root | path join $c.case
      mkdir $case_dir
      [respin.ncl leios-base.ncl leios-w49-dijkstra.ncl leios-w49.ncl] | each {|f| cp ($dir | path join $f) $case_dir } | ignore
      let target = $case_dir | path join $c.file
      let original = open --raw $target
      assert ($original | str contains $c.from) $"($c.case): ($c.file) no longer contains '($c.from)'"
      $original | str replace $c.from $c.to | save --force $target
      let spec_file = if $c.file == leios-w49.ncl { $c.file } else { "leios-w49-dijkstra.ncl" }
      let msg = try { spec load ($case_dir | path join $spec_file); "accepted" } catch {|e| $e.msg }
      assert ($msg | str contains $c.expect) $"($c.case): expected '($c.expect)', got:\n($msg)"
    }
  } finally {
    rm -rf $root
  }
  print "respin spec: ok"
}
