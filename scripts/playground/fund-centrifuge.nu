#! /usr/bin/env nu
use std/log
# Decrypt only if the file is sops-encrypted; otherwise read as plaintext.
def maybe-decrypt [file: path]: nothing -> string {
  let raw = open --raw $file
  if ($raw | str contains '"sops":') or ($raw | str contains 'sops:') {
    sops decrypt $file | str trim
  } else {
    $raw | str trim
  }
}
# Each batch spends the preceding batch's change at output 0. Bound the
# unconfirmed chain instead of submitting every dependent transaction at once.
def wait-for-change [tx: path, magic: int, timeout: duration]: nothing -> nothing {
  let txid = ^cardano-cli latest transaction txid --output-text --tx-file $tx | str trim
  let txin = $'($txid)#0'
  let deadline = (date now) + $timeout
  log info $'Waiting for change output ($txin) on-chain'
  loop {
    let utxos = ^cardano-cli latest query utxo --testnet-magic $magic --tx-in $txin --output-json | from json
    if $txin in ($utxos | columns) { return }
    if (date now) >= $deadline {
      error make {
        msg: $'Timed out waiting for ($txin). Stop here and inspect chain/mempool state before resuming.'
      }
    }
    sleep 5sec
  }
}
def main []: nothing -> nothing { }
# Resume only the exact signed chain. No keys are decrypted and no payments
# are rebuilt. A surviving change output proves inclusion of its ancestors.
def 'main resume' [
  recovery_dir: path
  --testnet-magic: int
  --confirm-every: int = 10
  --confirmation-timeout: duration = 15min
  --dry-run # Reconcile and report without submitting
]: nothing -> nothing {
  if $testnet_magic == null or $confirm_every <= 0 or $confirmation_timeout <= 0sec {
    error make {msg: 'Supply --testnet-magic and positive confirmation settings.'}
  }
  let dir = $recovery_dir | path expand
  let manifest = $dir | path join 'run.json'
  if ($manifest | path exists) {
    if (open $manifest).testnet_magic != $testnet_magic {
      error make {msg: 'Network magic differs from the saved funding run.'}
    }
  }
  let payments = open ($dir | path join 'payments.json')
  let files = glob ($dir | path join '*.txsigned') | sort --natural
  let expected = ($payments | length) / 100 | math ceil | into int
  if $expected == 0 or ($files | length) != $expected {
    error make {
      msg: 'Incomplete recovery directory: signed batch count does not match payments.json.'
    }
  }
  log info 'Checking saved transaction chain'
  let chain = $files | enumerate | each {|item|
    let start = $item.index * 100
    let end = [($start + 99) (($payments | length) - 1)] | math min
    if ($item.item | path basename) != $'tx-payments-($start)-($end).txsigned' {
      error make {msg: 'Missing or unexpected batch filename in recovery directory.'}
    }
    let txid = ^cardano-cli latest transaction txid --output-text --tx-file $item.item | str trim
    if $txid !~ '^[0-9a-fA-F]{64}$' { error make {msg: 'Invalid transaction ID from cardano-cli.'} }
    let view = ^cardano-cli debug transaction view --output-json --tx-file $item.item | from json
    if ($view.inputs | length) != 1 {
      error make {msg: 'Recovery requires the single-input chain produced by distribute.py.'}
    }
    {
      file: $item.item
      input: ($view.inputs | first)
      change: $'($txid)#0'
      expiry: ($view | get 'validity range' | get 'upper bound')
    }
  }
  for item in ($chain | enumerate | skip 1) {
    if $item.item.input != ($chain | get ($item.index - 1) | get change) {
      error make {msg: 'Saved transactions are not a contiguous change-output chain.'}
    }
  }
  let inputs = [$chain.0.input] | append $chain.change
  let args = $inputs | each {|txin| ['--tx-in' $txin]} | flatten
  let utxos = ^cardano-cli latest query utxo --testnet-magic $testnet_magic ...$args --output-json | from json
  let present = $inputs | enumerate | where {|i| $i.item in ($utxos | columns)}
  if ($present | length) != 1 {
    error make {
      msg: 'Cannot locate exactly one unspent chain frontier. Check node sync, network, competing spends and pending transactions; no transactions submitted.'
    }
  }
  let completed = $present.0.index
  let remaining = $chain | skip $completed
  let completed_outputs = ([
    ($completed * 100)
    ($payments | length)
  ] | math min)
  log info $'Confirmed prefix: ($completed_outputs) outputs; remaining: (($payments | length) - $completed_outputs).'
  if ($remaining | is-empty) {
    log info 'All saved batches are already on-chain. Nothing to submit.'
    return
  }
  let tip = ^cardano-cli latest query tip --testnet-magic $testnet_magic | from json
  if ($remaining | any {|tx| $tx.expiry != null and $tip.slot >= $tx.expiry}) {
    error make {
      msg: 'Remaining signed transactions have expired. Reconcile the confirmed shortfall and rebuild only that amount.'
    }
  }
  if $dry_run { return }
  log info 'Keep other spending jobs stopped and allow pending funding transactions to settle before resuming.'
  if (input 'Submit the remaining saved transactions? (y/N) ') != y { return }
  try {
    for item in ($remaining | enumerate) {
      log info $'Submitting ($item.item.file)'
      ^cardano-cli latest transaction submit --testnet-magic $testnet_magic --tx-file $item.item.file
      if (($item.index + 1) mod $confirm_every == 0) or ($item.index + 1 == ($remaining | length)) {
        (wait-for-change
          $item.item.file
          $testnet_magic
          $confirmation_timeout
        )
      }
    }
  } catch {|err|
    log error $'Resume stopped; all recovery files remain in ($dir). Let pending transactions settle, then run resume again.'
    error make $err
  }
  log info 'Funding complete. Recovery files retained; another resume will reconcile chain state again.'
}
def 'main send-funds' [
  --funding-address-secret: path
  --funding-signing-key-secret: path
  --destination-address-secret: path
  --testnet-magic: int
  --utxo-count: int
  --utxo-lovelace: int = 10000000
  --confirm-every: int = 10 # Wait for chain inclusion after this many batches of up to 100 outputs
  --confirmation-timeout: duration = 15min
]: nothing -> nothing {
  if ([
    $funding_address_secret
    $funding_signing_key_secret
    $destination_address_secret
    $testnet_magic
    $utxo_count
    $utxo_lovelace
  ] | any {is-empty}) {
    error make {msg: 'Missing CLI parameter.'}
  }
  if $utxo_count <= 0 or $utxo_lovelace <= 0 or $confirm_every <= 0 or $confirmation_timeout <= 0sec {
    error make {msg: 'Counts, lovelace and confirmation timeout must be positive.'}
  }
  # Resolve paths to absolute before the later `cd $tmp`, so relative paths
  # and bash process substitutions (/dev/fd/N) keep working.
  let funding_address_secret = $funding_address_secret | path expand
  let funding_signing_key_secret = $funding_signing_key_secret | path expand
  let destination_address_secret = $destination_address_secret | path expand
  if 'CARDANO_NODE_SOCKET_PATH' in $env {
    # --no-symlink: keep short symlinks intact for the AF_UNIX 108-byte limit.
    $env.CARDANO_NODE_SOCKET_PATH = ($env.CARDANO_NODE_SOCKET_PATH | path expand --no-symlink)
  }
  let funding_address = maybe-decrypt $funding_address_secret
  let destination_address = maybe-decrypt $destination_address_secret
  let payments = 1..$utxo_count | each {
		{$destination_address: $utxo_lovelace}
	}
  let starting_dir = pwd
  let tmp = mktemp --directory
  let cleanup = {
    cd $starting_dir
    rm --recursive --permanent $tmp
  }
  cd $tmp
  $payments | save $'($tmp)/payments.json'
  {testnet_magic: $testnet_magic} | save ($tmp | path join 'run.json')
  try {
    log info 'Building transactions'
    maybe-decrypt $funding_signing_key_secret | (
      ^$'($starting_dir)/scripts/distribute.py' --testnet-magic $testnet_magic --signing-key-file /dev/stdin --address $funding_address --payments-json $'($tmp)/payments.json'
    )
    log info $'Transactions built are in ($tmp)'
    if (input 'Submit transactions? (y/N) ') != y {
      # Preserve the signed chain for the resume command, without signing keys.
      let recovery = $'($starting_dir)/fund-centrifuge-unsent-(date now | format date "%Y%m%dT%H%M%SZ")'
      mkdir $recovery
      cd $starting_dir
      mv $'($tmp)/payments.json' $recovery
      mv $'($tmp)/run.json' $recovery
      let signed_files = (glob $'($tmp)/*.txsigned')
      if ($signed_files | length) > 0 {
        $signed_files | each {|f| mv $f $recovery }
      }
      let body_files = (glob $'($tmp)/*.txbody')
      if ($body_files | length) > 0 {
        $body_files | each {|f| mv $f $recovery }
      }
      log info $'Unsent transactions preserved in (ansi yellow)($recovery)(ansi reset)'
      log info $'Resume: scripts/playground/fund-centrifuge.nu resume "($recovery)" --testnet-magic ($testnet_magic)'
      rm --recursive --permanent $tmp
      return
    }
    log info 'Submitting transactions'
    let transactions = glob *.txsigned | sort --natural
    for item in ($transactions | enumerate) {
      let tx = $item.item
      log info $'Submitting ($tx)'
      ^cardano-cli latest transaction submit --testnet-magic $testnet_magic --tx-file $tx
      if (($item.index + 1) mod $confirm_every == 0) or ($item.index + 1 == ($transactions | length)) {
        wait-for-change $tx $testnet_magic $confirmation_timeout
      }
    }
  } catch {|err|
    # Retain only public artifacts; never preserve decrypted signing material.
    cd $starting_dir
    let recovery = ^mktemp --directory $'($starting_dir)/fund-centrifuge-recovery-XXXXXXXX' | str trim
    for artifact in (glob $'($tmp)/*.txsigned' | append (glob $'($tmp)/*.txbody') | append [
      $'($tmp)/payments.json'
      $'($tmp)/run.json'
    ]) {
      if ($artifact | path exists) { mv $artifact $recovery }
    }
    log error $'Funding interrupted. Signed transactions and payment plan preserved in ($recovery)'
    log error $'Resume: scripts/playground/fund-centrifuge.nu resume "($recovery)" --testnet-magic ($testnet_magic)'
    log error 'Let pending transactions settle before resuming; do not repeat the full funding request.'
    do --env $cleanup
    print --stderr $err.rendered
    error make $err
  }
  do --env $cleanup
  log info $'Done. Use (ansi green)get-funds(ansi reset) next.'
}
def 'main get-funds' [--address-secret: path, --testnet-magic: int, --json]: nothing -> record {
  let address_secret = $address_secret | path expand
  let result = cardano-cli query utxo --address (maybe-decrypt $address_secret) --testnet-magic $testnet_magic | from json | items {|k v| {
		($k): $v.value.lovelace
	}} | into record
  if $json {
    $result | to json
  } else {
    $result
  }
}
