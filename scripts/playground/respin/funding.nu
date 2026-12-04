# Step: fund the faucet and centrifuge, and set up the faucet's delegation
# accounts.
#
# Port of scripts/distribute.py, scripts/setup-delegation-accounts.py and
# scripts/playground/fund-centrifuge.nu. Those chained build-raw txs with
# fixed fees and deposits through each other's change. Here fan-out txs
# split the rich UTxO into one input per batch, then every batch is an
# independent `transaction build` tx spending only its own input, so fees and
# deposits come from the node and no tx depends on an unconfirmed one.
use std/log
use tools.nu
use node.nu
use tx.nu

# Payments per tx: ~6.5 KB of outputs, well under the 16 KB tx size limit.
const PAYMENTS_PER_TX = 100
# Delegation accounts per tx: each adds a certificate and a stake key witness.
const ACCOUNTS_PER_TX = 25
# Batches per fan-out tx, which itself has one output per batch.
const BATCHES_PER_FAN_OUT = 100
# Covers each batch tx's fee; the unspent rest returns to the rich key.
const FEE_ALLOWANCE = 2_000_000
# Concurrent build-sign-submit pipelines against the local node.
const SUBMIT_THREADS = 16

export def fund [spec: record, root: path]: nothing -> nothing {
  let f = $spec.funding
  let faucet_addr = tools reveal $f.faucet_wallet.address_secret
  let centrifuge_addr = tools reveal $f.centrifuge.address_secret
  let payments = [
    [name address count amount];
    [faucet $faucet_addr $f.faucet.count $f.faucet.amount]
    [delegation-utxos $faucet_addr $f.delegation_utxos.count $f.delegation_utxos.amount]
    [centrifuge $centrifuge_addr $f.centrifuge.count $f.centrifuge.amount]
  ]
  let payment_batches = $payments | each {|p|
    0..<$p.count | each { $"($p.address)+($p.amount)" } | chunks $PAYMENTS_PER_TX | enumerate | each {|c|
      {name: $"($p.name)-($c.index)", outs: $c.item, certs: [], keys: [], need: ($p.amount * ($c.item | length))}
    }
  } | flatten
  let accounts = delegation-accounts $spec $root $faucet_addr
  let batches = $payment_batches | append $accounts
  log info $"($batches | length) txs: ($payment_batches | length) payment batches, ($accounts | length) delegation account batches"

  # Two fan-out levels: one tx with an output per round, then every round's
  # fan-out in parallel, then every batch in parallel. Three waits for a block.
  let rounds = $batches | chunks $BATCHES_PER_FAN_OUT
  let round_amounts = $rounds | each {|r| ($r | get need | math sum) + ($r | length) * $FEE_ALLOWANCE + $FEE_ALLOWANCE }
  let round_ins = fan-out $spec $root funding-fan-out (tx rich-largest $spec $root) $round_amounts
  let batch_ins = $rounds | zip $round_ins | enumerate | par-each --keep-order --threads $SUBMIT_THREADS {|r|
    fan-out $spec $root $"funding-fan-out-($r.index)" $r.item.1 ($r.item.0 | get need | each {|n| $n + $FEE_ALLOWANCE })
  } | flatten
  log info $"($rounds | length) fan-outs in the chain"
  let txids = $batches | zip $batch_ins | par-each --threads $SUBMIT_THREADS {|pair|
    let batch = $pair.0
    tx submit $spec $root $"funding/($batch.name)" {ins: [$pair.1], outs: $batch.outs, certs: $batch.certs, keys: $batch.keys, proposals: [], votes: []}
  }
  tx wait-included $spec $root $txids 30min
  log info $"($txids | length) funding txs in the chain"
}

# One output per amount to the rich key, spending `input`. The outputs come
# first and in order in a `transaction build` tx; checked, not assumed.
def fan-out [spec: record, root: path, name: string, input: string, amounts: list<int>]: nothing -> list<string> {
  let rich_addr = open --raw $"(tx rich $spec $root).addr" | str trim
  let txid = tx submit $spec $root $name {
    ins: [$input]
    outs: ($amounts | each {|a| $"($rich_addr)+($a)" })
    certs: []
    keys: []
    proposals: []
    votes: []
  }
  tx wait-included $spec $root [$txid] 10min
  let ins = $amounts | enumerate | each {|a| $"($txid)#($a.index)" }
  # Checked once, before any batch spends an output.
  let verified = $root | path join txs $name verified
  if ($verified | path exists) { return $ins }
  let utxos = tx query $spec $root utxo ...($ins | each {|i| [--tx-in $i] } | flatten)
  for a in ($amounts | enumerate) {
    let got = $utxos | get --optional $"($txid)#($a.index)" | get --optional value.lovelace
    if $got != $a.item {
      error make {msg: $"fan-out output ($a.index) holds ($got), expected ($a.item)"}
    }
  }
  touch $verified
  $ins
}

# Stake keys from the faucet mnemonic (account 0, stake key i), each
# registered and funded at the base address of the rich payment key and
# that stake key, as setup-delegation-accounts.py did.
def delegation-accounts [spec: record, root: path, faucet_addr: string]: nothing -> list<record> {
  let d = $spec.funding.delegation_accounts
  let cli = tools cli $spec
  let era = $spec.genesis.start_era
  let magic = $spec.network_magic | into string
  let deposit = tx pparams $spec $root | get stakeAddressDeposit
  let dir = $root | path join funding delegation-accounts
  mkdir $dir
  let mnemonic = $dir | path join faucet.mnemonic
  tools reveal $spec.funding.faucet_wallet.mnemonic_secret | save --force $mnemonic
  let rich_vkey = $"(tx rich $spec $root).vkey"
  let accounts = try {
    0..<$d.count | each {|i|
      let base = $dir | path join $"stake-($i)"
      (tools exec $cli latest key derive-from-mnemonic
        --stake-key-with-number ($i | into string) --account-number 0
        --mnemonic-from-file $mnemonic --signing-key-file $"($base).skey") | ignore
      tools exec $cli latest key verification-key --signing-key-file $"($base).skey" --verification-key-file $"($base).xvkey" | ignore
      tools exec $cli latest key non-extended-key --extended-verification-key-file $"($base).xvkey" --verification-key-file $"($base).vkey" | ignore
      (tools exec $cli $era stake-address registration-certificate
        --stake-verification-key-file $"($base).vkey"
        --key-reg-deposit-amt ($deposit | into string)
        --out-file $"($base).cert") | ignore
      let addr = tools exec $cli latest address build --payment-verification-key-file $rich_vkey --stake-verification-key-file $"($base).vkey" --testnet-magic $magic | str trim
      let stake = tools exec $cli latest stake-address build --stake-verification-key-file $"($base).vkey" --testnet-magic $magic | str trim
      {index: $i, base: $addr, stake: $stake, out: $"($addr)+($d.amount)", cert: $"($base).cert", key: $"($base).skey"}
    }
  } finally {
    rm $mnemonic
  }
  # What `check` looks for, so it does not derive 2 addresses per account per poll.
  $accounts | select index base stake | to json | save --force ($dir | path join accounts.json)
  $accounts | chunks $ACCOUNTS_PER_TX | enumerate | each {|c|
    {
      name: $"delegation-accounts-($c.index)"
      outs: ($c.item | get out)
      certs: ($c.item | get cert)
      keys: ($c.item | get key)
      need: (($d.amount + $deposit) * ($c.item | length))
    }
  }
}

# What keeps every funding target from holding exactly the UTxOs the spec
# asks for; empty once they do.
export def check [spec: record, root: path]: nothing -> list<string> {
  let f = $spec.funding
  let at = {|addr| tx query $spec $root utxo --address $addr | values | get value.lovelace }
  let faucet = do $at (tools reveal $f.faucet_wallet.address_secret)
  let centrifuge = do $at (tools reveal $f.centrifuge.address_secret)
  let counts = [
    [target found want];
    [faucet ($faucet | where $it == $f.faucet.amount | length) $f.faucet.count]
    [delegation-utxos ($faucet | where $it == $f.delegation_utxos.amount | length) $f.delegation_utxos.count]
    [centrifuge ($centrifuge | where $it == $f.centrifuge.amount | length) $f.centrifuge.count]
  ]
  let counts = $counts | where {|c| $c.found != $c.want } | each {|o| $"($o.target): ($o.found) UTxOs of the spec amount, want ($o.want)" }
  let accounts = open ($root | path join funding delegation-accounts accounts.json)
  if ($accounts | length) != $f.delegation_accounts.count {
    error make {msg: $"accounts.json lists ($accounts | length) delegation accounts, the spec ($f.delegation_accounts.count)"}
  }
  let unregistered = $accounts | where {|a| tx query $spec $root stake-address-info --address $a.stake | is-empty } | get index
  let held = tx query $spec $root utxo ...($accounts | each {|a| [--address $a.base] } | flatten)
  | values | where value.lovelace == $f.delegation_accounts.amount | get address
  let unfunded = $accounts | where base not-in $held | get index
  $counts
  | append (if ($unregistered | is-not-empty) { $"delegation accounts not registered: ($unregistered | first 10 | str join ', ')" })
  | append (if ($unfunded | is-not-empty) { $"delegation accounts without their ($f.delegation_accounts.amount) lovelace: ($unfunded | first 10 | str join ', ')" })
  | compact
}
