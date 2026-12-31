#!/usr/bin/env nu
# Offline checks against a minimal Conway/Dijkstra ledger-state fixture.
use std/assert
source ../query-delegation.nu
hide main
def estimate [ledger: record, --epoch: int = 42, --id: string = drep-keyHash-ours] {
  let amounts = $ledger | to json -r | ^jq -nce --stream --arg drep $id --argjson epoch $epoch -f $drep_mark_filter | from json
  let mark = summarize-drep-mark $amounts
  drep-voting $mark $mark.our_active_stake
}
def run-tests [] {
  # A named network takes precedence over a previously sourced shell default.
  with-env {UNSTABLE: "", USE_SHELL_BINS: "false", CARDANO_DEFAULT_UNSTABLE: "false"} {
    assert equal (select-cli {UNSTABLE: true}) "cardano-cli-ng"
    assert equal (select-cli {UNSTABLE: false}) "cardano-cli"
    with-env {UNSTABLE: "false"} { assert equal (select-cli {UNSTABLE: true}) "cardano-cli" }
    with-env {USE_SHELL_BINS: "true"} { assert equal (select-cli {UNSTABLE: true}) "cardano-cli" }
  }
  let accounts = {
    keyHash-a: {
      drep: drep-keyHash-ours
      balance: 5
      reward: 5
      deposit: 200
    }
    scriptHash-b: {drep: drep-keyHash-ours, reward: 7}
    keyHash-c: {drep: drep-alwaysAbstain, balance: 500}
    keyHash-d: {drep: drep-alwaysNoConfidence, balance: 37}
    keyHash-e: {drep: drep-scriptHash-other, balance: 100}
    keyHash-f: {drep: drep-keyHash-expiring, balance: 44}
    keyHash-g: {drep: drep-keyHash-gone, balance: 123}
  }
  let proposals = [
    {
      actionId: {txId: a, govActionIx: 0}
      expiresAfter: 48
      proposalProcedure: {
        deposit: 11
        returnAddr: {
          credential: {keyHash: a}
        }
      }
    }
    {
      expiresAfter: 42
      proposalProcedure: {
        deposit: 13
        returnAddr: {
          credential: {scriptHash: b}
        }
      }
    }
    {
      expiresAfter: 42
      proposalProcedure: {
        deposit: 17
        returnAddr: {
          credential: {keyHash: c}
        }
      }
    }
  ]
  let ledger = {
    lastEpoch: 42
    stateBefore: {
      esLState: {
        delegationState: {
          dstate: {accounts: $accounts}
          vstate: {
            numDormantEpochs: 0
            dreps: {
              keyHash-ours: {expiry: 55}
              scriptHash-other: {expiry: 43}
              keyHash-expiring: {expiry: 42}
            }
          }
        }
        utxoState: {
          stake: {
            credentials: {keyHash-a: 101, keyHash-c: 700}
          }
          ppups: {proposals: $proposals}
        }
      }
    }
  }
  # Count balance once, include proposal deposits, ignore deregistered DReps.
  let mark = estimate $ledger
  assert equal $mark.our_stake (101 + 5 + 7 + 11 + 13)
  assert equal $mark.active_stake 237
  assert equal $mark.expired_stake 44
  assert equal $mark.always_abstain 1217
  assert equal $mark.always_noconf 37
  assert equal $mark.stake_total 1535
  assert equal $mark.denominator 274
  assert equal $mark.share "50.0%"
  assert equal (estimate $ledger --id "").denominator 274
  assert equal (
    estimate (
      $ledger
      | update stateBefore.esLState.delegationState.dstate.accounts.keyHash-a.drep null
    )
  ).our_stake 20
  # Our share can drop solely because another DRep gains previously abstaining stake.
  let moved = estimate (
    $ledger
    | update stateBefore.esLState.delegationState.dstate.accounts.keyHash-c.drep drep-scriptHash-other
  )
  assert equal $moved.our_stake $mark.our_stake
  assert equal $moved.denominator 1491
  assert equal $moved.share (pct 137 1491)
  let current = $mark | merge {active_count: 2, expired_count: 1}
  let summary = drep-summary $current $moved --show-mark
  assert equal ($summary | last) {Metric: "Our Voting Share", Current: $mark.share, "Mark (next est.)": $moved.share}
  assert equal (drep-summary $current null --show-mark | last | get "Mark (next est.)") "n/a"
  let expired = estimate $ledger --id drep-keyHash-expiring
  assert equal $expired.our_stake 44
  assert equal $expired.our_active_stake 0
  # The expiry clock pauses when no proposals remain open after enactment.
  let dormant = estimate ($ledger | update stateBefore.esLState.utxoState.ppups.proposals [])
  assert equal $dormant.our_stake 113
  assert equal $dormant.expired_stake 0
  let enacted = estimate (
    $ledger
    | upsert stateBefore.esLState.utxoState.ppups.nextRatifyState {enactedGovActions: [$proposals.0]}
  )
  assert equal $enacted.expired_stake 0
  let extended = estimate (
    $ledger
    | update stateBefore.esLState.delegationState.vstate.numDormantEpochs 1
  )
  assert equal $extended.expired_stake 0
  assert error { estimate $ledger --epoch 43 }
  assert error { estimate ($ledger | reject stateBefore.esLState.utxoState.stake) }
  print "DRep estimate tests passed."
}
run-tests
