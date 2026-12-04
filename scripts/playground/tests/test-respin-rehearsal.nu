#!/usr/bin/env nu
# Rehearse a respin on a throwaway local chain: genesis, pool keys, the node
# under faketime, pool registration, governance, funding, milestones, and
# advancing to the next epoch. Real tools from the spec's pins, a private
# tmux server, nothing outside a temp dir. The faucet wallet and centrifuge
# address are throwaway keys: the spec's secrets are never read.
# Needs nix and network access.
#
#   nu scripts/playground/tests/test-respin-rehearsal.nu scripts/playground/respin/leios-w49.ncl [--small]
const respin = path self ../respin/respin.nu
use std/log
use ../respin/spec.nu
use ../respin/tools.nu

def main [
  spec: path
  --small # Fund a few UTxOs of each kind instead of the spec's counts
]: nothing -> nothing {
  let ctx = {
    root: (^mktemp -d | str trim)
    tmux: ($env.XDG_RUNTIME_DIR | path join $"respin-rehearsal-(random chars --length 6)")
  }
  mkdir $ctx.tmux
  try {
    let rehearsal = throwaway-spec $spec $ctx.root $small
    let s = spec load $rehearsal
    let before_start = ($s.genesis.start_time | into datetime) - 30sec | format date "%+"
    step $ctx genesis $rehearsal
    step $ctx pool-keys $rehearsal
    step $ctx node $rehearsal --at $before_start --via tmux
    step $ctx register-pools $rehearsal
    step $ctx govern $rehearsal
    step $ctx actions $rehearsal
    step $ctx milestones $rehearsal
    # Up to the last milestone's epoch, then fund there: the funding txs are
    # the load that makes the pools produce and certify endorser blocks.
    let last = $s.milestones | get epoch | math max
    for epoch in 1..$last {
      step $ctx advance $rehearsal --to ($epoch | into string) --via tmux
    }
    step $ctx wait-epoch $rehearsal --epoch ($last | into string)
    step $ctx fund $rehearsal
    step $ctx milestones $rehearsal
  } finally {
    # A node left running would hold the socket of the next rehearsal.
    try { step $ctx stop-node $spec } catch {|s| log error $"stop-node: ($s.msg)" }
    with-env {TMUX_TMPDIR: $ctx.tmux} { ^tmux kill-server | complete | ignore }
    rm -rf $ctx.root $ctx.tmux
  }
  log info "respin rehearsal: ok"
}

def --wrapped step [ctx: record, ...args: string]: nothing -> nothing {
  log info $"respin ($args | first)"
  with-env {TMUX_TMPDIR: $ctx.tmux} { ^nu $respin ...$args --root $ctx.root }
}

# The spec with throwaway faucet and centrifuge keys in place of the secrets.
def throwaway-spec [spec: path, root: path, small: bool]: nothing -> path {
  let s = spec load $spec
  let cli = tools cli $s
  let dir = $root | path join throwaway
  mkdir $dir
  let magic = $s.network_magic | into string
  ^$cli latest key generate-mnemonic --size 24 --out-file ($dir | path join faucet.mnemonic)
  (^$cli latest key derive-from-mnemonic --payment-key-with-number 0 --account-number 0
    --mnemonic-from-file ($dir | path join faucet.mnemonic) --signing-key-file ($dir | path join faucet.skey))
  ^$cli latest key verification-key --signing-key-file ($dir | path join faucet.skey) --verification-key-file ($dir | path join faucet.vkey)
  ^$cli latest address build --payment-verification-key-file ($dir | path join faucet.vkey) --testnet-magic $magic | save ($dir | path join faucet.addr)
  ^$cli latest address key-gen --verification-key-file ($dir | path join centrifuge.vkey) --signing-key-file ($dir | path join centrifuge.skey)
  ^$cli latest address build --payment-verification-key-file ($dir | path join centrifuge.vkey) --testnet-magic $magic | save ($dir | path join centrifuge.addr)
  # Small, but still 24 txs of ~6.5 KB: more than one ranking block holds,
  # so the pools must forge and certify an endorser block.
  let counts = if $small {
    let common = "
  funding.faucet.count | force = 1000,
  funding.delegation_utxos.count | force = 20,
  funding.delegation_accounts.count | force = 30,"
    # A spec that leaves the centrifuge unfunded already forces its count.
    let centrifuge = if $s.funding.centrifuge.count > 0 { "
  funding.centrifuge.count | force = 1100," } else { "" }
    $"($common)($centrifuge)"
  } else { "" }
  let file = $root | path join rehearsal.ncl
  $"\(import \"($spec | path expand)\"\) & {
  funding.faucet_wallet.address_secret | force = \"($dir | path join faucet.addr)\",
  funding.faucet_wallet.mnemonic_secret | force = \"($dir | path join faucet.mnemonic)\",
  funding.centrifuge.address_secret | force = \"($dir | path join centrifuge.addr)\",($counts)
}
" | save $file
  $file
}
