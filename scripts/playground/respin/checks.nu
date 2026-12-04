# Preconditions that need no running node. Each fails with what differs.
#
# Verification uses the repo copies named in the spec, so it does not depend
# on any IPFS gateway. Whether the published copies are reachable is a
# separate, informational question: see `served`.
use tools.nu

# The constitution: the guardrails script hashes to script_hash, and the
# anchor document hashes to anchor_hash and, for ipfs:// URLs, to its CID.
export def constitution [spec: record]: nothing -> nothing {
  let c = $spec.governance.constitution
  let cli = tools cli $spec
  let script = tools repo-path $c.script_file
  let script_hash = tools exec $cli hash script --script-file $script | str trim
  if $script_hash != $c.script_hash {
    error make {msg: $"($c.script_file) hashes to ($script_hash), the spec says ($c.script_hash)"}
  }
  let anchor = tools repo-path $c.anchor_file
  let anchor_hash = tools exec $cli hash anchor-data --file-binary $anchor | str trim
  if $anchor_hash != $c.anchor_hash {
    error make {msg: $"($c.anchor_file) hashes to ($anchor_hash), the spec says ($c.anchor_hash)"}
  }
  if ($c.anchor_url | str starts-with ipfs://) {
    let cid = $c.anchor_url | str replace ipfs:// ''
    let local = raw-cid $anchor
    if $local != ($cid | ^tr a-z A-Z) {
      error make {msg: $"($c.anchor_file) is not the content of ($c.anchor_url)"}
    }
  }
}

# Every pool's metadata URL serves the repo copy, so the hash registered on
# chain is the hash of the reviewed file. Deploy static/ first when it fails.
export def pool-metadata [spec: record]: nothing -> nothing {
  let cli = tools cli $spec
  for group in ($spec.pools | get group | uniq) {
    let url = $"($spec.pool_network.metadata_base_url)/($group).json"
    let file = tools repo-path static pools.play.dev.cardano.org $"($group).json"
    let want = tools exec $cli latest stake-pool metadata-hash --pool-metadata-file $file | str trim
    let served = ^mktemp | str trim
    let got = try {
      let body = try { http get --raw $url } catch {|e|
        error make {msg: $"($url) is not served: ($e.msg); deploy static/pools.play.dev.cardano.org first"}
      }
      $body | save --force $served
      tools exec $cli latest stake-pool metadata-hash --pool-metadata-file $served | str trim
    } finally {
      rm $served
    }
    if $got != $want {
      error make {msg: $"($url) serves a file hashing to ($got), the repo copy hashes to ($want); deploy static/pools.play.dev.cardano.org first"}
    }
  }
}

# Every pool's cost is at least the genesis minPoolCost, or registration fails.
export def pool-cost [spec: record, root: path]: nothing -> nothing {
  let min = open ($root | path join genesis rundir shelley-genesis.json) | get protocolParams.minPoolCost
  let low = $spec.pools | where cost < $min
  if ($low | is-not-empty) {
    error make {msg: $"pool cost below minPoolCost ($min): ($low | get name | str join ', ')"}
  }
}

# Which gateways serve the anchor document right now. Informational: tools
# outside the respin fetch anchors, and gateways rate limit and change.
export def served [spec: record, gateways: list<string>]: nothing -> table<gateway: string, status: string> {
  let c = $spec.governance.constitution
  let cid = $c.anchor_url | str replace ipfs:// ''
  let want = tools repo-path $c.anchor_file | open --raw $in | hash sha256
  $gateways | each {|g|
    let status = try {
      let got = http get --raw --max-time 20sec $"($g)/ipfs/($cid)" | hash sha256
      if $got == $want { "serves it" } else { "serves other content" }
    } catch {|e| $e.msg }
    {gateway: $g, status: $status}
  }
}

# CIDv1, raw codec, sha2-256: the CID IPFS gives a single-block file. The
# base32 is uppercase; nu 0.112 has no lowercase that 0.117 does not warn on.
def raw-cid [file: path]: nothing -> string {
  let digest = open --raw $file | into binary | hash sha256 --binary
  $"B(0x[01 55 12 20] | bytes add --end $digest | encode base32 --nopad)"
}
