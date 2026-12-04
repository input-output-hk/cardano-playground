# What changed upstream between the ouroboros-leios release a spec was made
# for and a newer one: the facts a respin review starts from, collected the
# same way every time. Judging them is the respin-triage skill's job.
use tools.nu
use diff.nu

const LEIOS = "github:input-output-hk/ouroboros-leios"

# cardano-cli commands the respin steps run, each checked by its --help.
# `era` stands for the spec's start era.
const CLI_COMMANDS = [
  [era genesis create-testnet-data]
  [era transaction build]
  [era transaction sign]
  [era transaction submit]
  [era stake-pool registration-certificate]
  [era stake-pool deregistration-certificate]
  [era stake-address registration-certificate]
  [era stake-address stake-delegation-certificate]
  [era stake-address vote-delegation-certificate]
  [era governance committee create-hot-key-authorization-certificate]
  [era governance drep registration-certificate]
  [era governance action create-constitution]
  [era governance vote create]
  [era node key-gen-BLS]
  [era query utxo]
  [era query ledger-state]
  [era query tx-mempool]
  [era query committee-state]
  [era query drep-state]
  [era query constitution]
  [era query stake-address-info]
  [era query stake-pools]
  [era query protocol-parameters]
  [latest key derive-from-mnemonic]
  [latest address build]
  [latest address info]
  [latest stake-pool id]
  [latest node issue-op-cert]
  [latest governance committee key-hash]
  [hash script]
  [hash anchor-data]
  [transaction txid]
]

# The drift report from ouroboros-leios `from` to `to`, both refs (tags or
# commits). `from` defaults to the spec's pins.dijkstra_genesis flake.
export def report [spec: record, to: string, from: oneof<string, nothing>]: nothing -> record {
  let from = if $from != null { $from } else { leios-rev-of $spec }
  let old = leios $from
  let new = leios $to
  let old_spec = $spec | update pins.node $old.node
  let new_spec = $spec | update pins.node $new.node
  {
    from: {ref: $from, rev: $old.rev, node: $old.node}
    to: {ref: $to, rev: $new.rev, node: $new.node}
    release: (release $to)
    changelog: (added-lines ($old.src | path join CHANGELOG.md) ($new.src | path join CHANGELOG.md))
    leios_commits: (commits input-output-hk/ouroboros-leios $old.rev $new.rev)
    node_commits: (commits intersectmbo/cardano-node ($old.node | rev-of) ($new.node | rev-of))
    testnet_config: (testnet-config $old.src $new.src)
    versions: {
      cli: {from: (version (tools cli $old_spec)), to: (version (tools cli $new_spec))}
      node: {from: (version (tools node-bin $old_spec cardano-node)), to: (version (tools node-bin $new_spec cardano-node))}
    }
    cli_help: (help-changes $spec (tools cli $old_spec) (tools cli $new_spec))
    synthesizer_help: (help-diff (tools node-bin $old_spec db-synthesizer) (tools node-bin $new_spec db-synthesizer) [])
  }
}

def leios-rev-of [spec: record]: nothing -> string {
  let flake = $spec.pins.dijkstra_genesis.flake
  if not ($flake | str starts-with $"($LEIOS)/") {
    error make {msg: $"($spec.label) does not pin its dijkstra genesis to ouroboros-leios; pass --from"}
  }
  $flake | rev-of
}

def rev-of []: string -> string { split row / | last }

# A leios ref's source, its commit, and the node it pins: the
# cardano-node-leios input of its flake.lock.
def leios [ref: string]: nothing -> record<src: path, rev: string, node: string> {
  let result = ^nix flake prefetch --json $"($LEIOS)/($ref)" | complete
  if $result.exit_code != 0 { error make {msg: $"nix flake prefetch ($LEIOS)/($ref) failed:\n($result.stderr)"} }
  let fetched = $result.stdout | from json
  let lock = open --raw ($fetched.storePath | path join flake.lock) | from json | get nodes
  let input = $lock | get root.inputs.cardano-node-leios
  let node = $lock | get $input | get locked
  {src: $fetched.storePath, rev: $fetched.locked.rev, node: $"github:($node.owner)/($node.repo)/($node.rev)"}
}

# The release notes of a tag; null when the ref has no release, as a commit
# never does.
def release [ref: string]: nothing -> oneof<record, nothing> {
  let result = ^gh api $"repos/input-output-hk/ouroboros-leios/releases/tags/($ref)" | complete
  if $result.exit_code == 0 {
    $result.stdout | from json | select name body
  } else if ($result.stdout | str contains '"status":"404"') {
    null
  } else {
    error make {msg: $"gh api releases/tags/($ref) failed:\n($result.stderr)($result.stdout)"}
  }
}

def commits [repo: string, from: string, to: string]: nothing -> table<sha: string, title: string> {
  if $from == $to { return [] }
  let result = ^gh api --paginate $"repos/($repo)/compare/($from)...($to)" --jq '.commits[] | {sha: .sha[0:12], title: (.commit.message | split("\n") | .[0])}' | complete
  if $result.exit_code != 0 { error make {msg: $"gh api compare ($repo) ($from)...($to) failed:\n($result.stderr)"} }
  $result.stdout | lines | each { from json }
}

def added-lines [old: path, new: path]: nothing -> list<string> {
  let before = open --raw $old | lines
  open --raw $new | lines | where $it not-in $before | where $it != ""
}

# Leaf changes in every testnet/config JSON file, and files added or dropped.
def testnet-config [old: path, new: path]: nothing -> table<file: string, change: string, field: string, before: any, after: any> {
  let names = {|src| ls ($src | path join testnet config) | where name ends-with .json | get name | path basename }
  let old_files = do $names $old
  let new_files = do $names $new
  let file = {|src, name| open ($src | path join testnet config $name) }
  $old_files | append $new_files | uniq | each {|name|
    let before = if $name in $old_files { do $file $old $name } else { {} }
    let after = if $name in $new_files { do $file $new $name } else { {} }
    diff values $before $after | collapse-arrays $before $after | insert file $name
  } | flatten | select file change field before after
}

# One row per array whose elements changed, with both lengths, in place of a
# row per element: a grown cost model is one change, not a hundred.
def collapse-arrays [before: any, after: any]: table -> table {
  let rows = $in | insert parent {|r| if ($r.segments | last) =~ '^\d+$' { $r.segments | drop 1 } }
  let leaves = $rows | where parent == null | reject parent segments
  let arrays = $rows | where parent != null | insert array {|r| $r.parent | str join . } | group-by --to-table array | each {|g|
    let path = $g.items.0.parent | into cell-path
    let len = {|v| $v | get --optional $path | default [] | length }
    {change: $"($g.items | length) elements", field: $g.array, before: $"length (do $len $before)", after: $"length (do $len $after)"}
  }
  $leaves | append $arrays
}

# Version and git rev: the version number alone stays put across leios releases.
def version [bin: path]: nothing -> string {
  tools exec $bin --version | lines | str trim | str join "; "
}

# Every respin cli command whose --help changed, with a unified diff.
def help-changes [spec: record, old: path, new: path]: nothing -> table<command: string, diff: string> {
  $CLI_COMMANDS | each {|c|
    let args = $c | each {|w| if $w == era { $spec.genesis.start_era } else { $w } }
    {command: ($args | str join " "), diff: (help-diff $old $new $args)}
  } | where diff != ""
}

# A unified diff of `bin ...args --help` between two builds; "" when equal.
# optparse prints help to stderr and exits non-zero, so both streams count.
def help-diff [old: path, new: path, args: list<string>]: nothing -> string {
  let dir = ^mktemp -d | str trim
  try {
    for side in [[old $old] [new $new]] {
      let r = ^$side.1 ...$args --help | complete
      $"($r.stdout)($r.stderr)" | str replace --all ($side.1 | path dirname | path dirname) "<store>" | save ($dir | path join $side.0)
    }
    ^diff -u ($dir | path join old) ($dir | path join new) | complete | get stdout
  } finally {
    rm -rf $dir
  }
}
