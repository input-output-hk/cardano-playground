# Build, sign and submit txs on the local node. The rich UTxO key signs and
# takes the change; `transaction build` computes fee and deposits from the
# node's protocol parameters.
use tools.nu
use node.nu

# The cli arguments that point every query and submission at the local node.
export def net [spec: record, root: path]: nothing -> list<string> {
  [--socket-path (node socket $root) --testnet-magic ($spec.network_magic | into string)]
}

# A query against the local node, parsed. The first arg names the query;
# the node arguments follow it, before the query's own options.
export def --wrapped query [spec: record, root: path, what: string, ...args: string]: nothing -> any {
  tools exec (tools cli $spec) $spec.genesis.start_era query $what ...(net $spec $root) ...$args | from json
}

export def pparams [spec: record, root: path]: nothing -> record {
  query $spec $root protocol-parameters
}

# The rich UTxO key's files, without extension.
export def rich [spec: record, root: path]: nothing -> path {
  $root | path join genesis envs $spec.env utxo-keys rich-utxo
}

# The rich key's largest UTxO, as a tx input.
export def rich-largest [spec: record, root: path]: nothing -> string {
  let addr = open --raw $"(rich $spec $root).addr" | str trim
  query $spec $root utxo --address $addr
  | transpose txin out | sort-by {|u| $u.out.value.lovelace } | last | get txin
}

# Submit a tx made of `parts` and return its id. Every field is required:
#   ins:   tx inputs, at least one   outs: "addr+lovelace" outputs
#   certs: certificate files         keys: signing keys besides the rich key
#   proposals: governance action files   votes: vote files
# Rerunnable by `name`: a tx already submitted under it returns its id, one
# signed but not submitted is submitted as signed, so a retried step never
# builds a second tx spending other inputs.
export def submit [
  spec: record
  root: path
  name: string # Directory under txs/ for the tx files
  parts: record<certs: list<string>, keys: list<string>, outs: list<string>, ins: list<string>, proposals: list<string>, votes: list<string>>
]: nothing -> string {
  let cli = tools cli $spec
  let era = $spec.genesis.start_era
  let n = net $spec $root
  node tip $spec $root | ignore
  let r = rich $spec $root
  let rich_addr = open --raw $"($r).addr" | str trim
  if ($parts.ins | is-empty) { error make {msg: $"tx ($name) has no inputs"} }
  let keys = [$"($r).skey"] | append $parts.keys
  let dir = $root | path join txs $name
  mkdir $dir
  let body = $dir | path join tx.body
  let signed = $dir | path join tx.signed
  let submitted = $dir | path join submitted
  if ($submitted | path exists) { return (open --raw $submitted | str trim) }
  if not ($signed | path exists) { build-sign $cli $era $n $parts $rich_addr $keys $body $signed $spec.ipfs_gateway }
  tools exec $cli $era transaction submit ...$n --tx-file $signed | ignore
  let id = tools exec $cli $era transaction txid --output-text --tx-file $signed | str trim
  $id | save $submitted
  $id
}

def build-sign [
  cli: path, era: string, n: list<string>, parts: record, rich_addr: string, keys: list<string>
  body: path, signed: path, ipfs_gateway: string
]: nothing -> nothing {
  with-env {IPFS_GATEWAY_URI: $ipfs_gateway} {
    (tools exec $cli $era transaction build ...$n
      ...($parts.ins | each {|i| [--tx-in $i] } | flatten)
      ...($parts.outs | each {|o| [--tx-out $o] } | flatten)
      ...($parts.certs | each {|c| [--certificate-file $c] } | flatten)
      ...($parts.proposals | each {|p| [--proposal-file $p] } | flatten)
      ...($parts.votes | each {|v| [--vote-file $v] } | flatten)
      --change-address $rich_addr
      --witness-override ($keys | length | into string)
      --out-file $body) | ignore
  }
  (tools exec $cli $era transaction sign
    --tx-body-file $body
    ...($keys | each {|k| [--signing-key-file $k] } | flatten)
    --out-file $signed) | ignore
}

# Wait until every tx's first output is in the UTxO set. A tx seen there
# once is marked, so a rerun does not wait on outputs spent since.
export def wait-included [spec: record, root: path, txids: list<string>, timeout: duration]: nothing -> nothing {
  let marks = $root | path join txs included
  mkdir $marks
  let deadline = (date now) + $timeout
  mut pending = $txids | where {|t| not ($marks | path join $t | path exists) }
  while ($pending | is-not-empty) {
    if (date now) > $deadline {
      error make {msg: $"($pending | length) txs not in the chain after ($timeout): ($pending | first 3 | str join ', ')"}
    }
    let found = query $spec $root utxo ...($pending | each {|t| [--tx-in $"($t)#0"] } | flatten)
    | columns | each { str replace --regex '#\d+$' '' }
    $found | each {|t| touch ($marks | path join $t) } | ignore
    $pending = $pending | where $it not-in $found
    if ($pending | is-not-empty) { sleep 5sec }
  }
}
