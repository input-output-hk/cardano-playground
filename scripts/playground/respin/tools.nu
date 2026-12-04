# Tools and sources named by a spec's pins. Every step calls these by store
# path, so no PATH, alias or devShell decides which build runs.

# The cardano-cli binary built from pins.node.
export def cli [spec: record]: nothing -> path {
  node-bin $spec cardano-cli
}

# Paths in a spec are relative to the repo root.
const REPO = path self ../../..

export def repo-path [...parts: string]: nothing -> path {
  $REPO | path join ...$parts
}

# A binary of pins.node: cardano-node, cardano-cli, db-synthesizer, db-analyser.
export def node-bin [spec: record, name: string]: nothing -> path {
  build $"($spec.pins.node)#($name)" | path join bin $name
}

# faketime built from the node pin's own nixpkgs, so libfaketime and the node
# load the same glibc.
export def faketime [spec: record]: nothing -> path {
  build nixpkgs#libfaketime --inputs-from $spec.pins.node | path join bin faketime
}

# The store path of a pinned flake's source tree.
export def flake-path [ref: string]: nothing -> path {
  let result = ^nix flake prefetch --json $ref | complete
  if $result.exit_code != 0 {
    error make {msg: $"nix flake prefetch ($ref) failed:\n($result.stderr)"}
  }
  $result.stdout | from json | get storePath
}

def --wrapped build [installable: string, ...flags: string]: nothing -> path {
  let result = ^nix build --no-link --print-out-paths ...$flags $installable | complete
  if $result.exit_code != 0 {
    error make {msg: $"nix build ($installable) failed:\n($result.stderr)"}
  }
  $result.stdout | str trim
}

# The plaintext of a secret file: sops encrypted files are decrypted, plain
# files read as they are. Relative paths are inside the repo. Never print it.
export def reveal [file: string]: nothing -> string {
  let full = if ($file | str starts-with /) { $file } else { repo-path $file }
  let raw = open --raw $full
  if ($raw | str contains '"sops":') or ($raw | str contains "\nsops:") {
    let result = ^sops --decrypt $full | complete
    if $result.exit_code != 0 {
      error make {msg: $"sops could not decrypt ($file):\n($result.stderr)"}
    }
    $result.stdout | str trim
  } else {
    $raw | str trim
  }
}

# Run a pinned binary; fail with its stderr, return its stdout.
export def --wrapped exec [bin: path, ...args: string]: nothing -> string {
  let result = ^$bin ...$args | complete
  if $result.exit_code != 0 {
    error make {msg: $"($bin | path basename) ($args | str join ' ') failed:\n($result.stderr)"}
  }
  $result.stdout
}
