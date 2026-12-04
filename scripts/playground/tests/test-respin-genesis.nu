#!/usr/bin/env nu
# Golden test for the genesis step: generate each deployed respin with its
# pinned cli and template, and compare with the genesis files and node
# config its pins.deployed iohk-nix commit runs.
#
# Needs nix and network access to build the pinned cardano-cli.
use std/assert
use ../respin/spec.nu
use ../respin/genesis.nu
use ../respin/pools.nu
const respin = path self ../respin
const secrets = path self ../../../secrets

def main [...specs: string] {
  let specs = if ($specs | is-empty) { [leios-w42.ncl leios-w49.ncl] } else { $specs }
  for file in $specs {
    let s = spec load ($respin | path join $file)
    let root = ^mktemp -d | str trim
    try {
      genesis generate $s $root
      genesis check $s $root
      let off = genesis diff-deployed $s $root
      assert ($off | is-empty) $"($s.label) differs from ($s.pins.deployed.flake):\n($off | table --expand | into string)"

      # Every key file the steps write has a committed counterpart: the
      # layout colmena deploys from. Secrets hold more, from later steps.
      pools create-keys $s $root
      pools check-keys $s $root
      for dir in [[groups groups] [("genesis/envs" | path join $s.env) ("envs" | path join $s.env)]] {
        let made = glob ($root | path join $dir.0 "**/*") --no-dir | each {|p| $p | path relative-to ($root | path join $dir.0) }
        let committed = glob ($secrets | path join $dir.1 "**/*") --no-dir | each {|p| $p | path relative-to ($secrets | path join $dir.1) }
        let unknown = $made | where $it not-in $committed
        assert ($unknown | is-empty) $"($s.label): no committed counterpart in secrets/($dir.1): ($unknown | str join ', ')"
      }
    } finally {
      rm -rf $root
    }
    print $"($s.label): genesis, node config and pool keys match the deployment"
  }
}
