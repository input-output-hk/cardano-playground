# Leios respin for rc-2026w42, 2026-10-19, reconstructed from
# docs/historical/leios-spin-up-dijkstra.sh at 10049b10.
let r = import "respin.ncl" in
(import "leios-base.ncl")
& {
  label = "rc-2026w42",
  pins = {
    # iohk-nix master "cardano-lib: leios w42 respin"
    deployed = { flake = "github:input-output-hk/iohk-nix/396cb6284309197c8b60a374df1c891ef723d222", env = "leios" },
    # flake.lock after b29e4e72 "bump: ... for leios w42"
    node = "github:intersectmbo/cardano-node/2d6a2a66415cc1d58c18ed3ee83ce719713fc97d",
    # iohk-nix 4748b8f: its dijkstra.json matches the deployed w42 genesis. It
    # was committed 2026-10-22, after the respin had edited the genesis by hand.
    template = "github:input-output-hk/iohk-nix/4748b8fc398b1c29b8ab4ea36a7b6c6d4cf1ceec",
    dijkstra_genesis = {
      flake = "github:input-output-hk/iohk-nix/4748b8fc398b1c29b8ab4ea36a7b6c6d4cf1ceec",
      path = "cardano-lib/testnet-template/dijkstra.json",
    },
  },
  genesis.start_time = "2026-10-18T00:00:00Z",
  node_config_overrides = {
    ExperimentalHardForksEnabled = true,
    TraceOptions = {
      "Consensus.LeiosKernel" = { maxFrequency = 0, severity = "Debug" },
      "Consensus.LeiosPeer" = { maxFrequency = 0, severity = "Debug" },
      "LeiosFetch.Remote" = { maxFrequency = 0, severity = "Debug" },
      "LeiosNotify.Remote" = { maxFrequency = 0, severity = "Debug" },
    },
  },
  milestones = [
    { epoch = 0, check = 'pools-registered, reason = "backbone pools registered with BLS keys in the start epoch" },
    { epoch = 0, check = 'bootstrap-pool-retired, reason = "bootstrap pool retirement submitted" },
    { epoch = 0, check = 'cc-hot-keys-authorized, reason = "CC hot keys authorized" },
    { epoch = 0, check = 'drep-registered, reason = "drep-0 registered" },
    { epoch = 0, check = 'cost-models-match, reason = "genesis cost models in effect from epoch 0" },
    { epoch = 2, check = 'bls-keys-in-committee, reason = "at least 2 epoch rollovers after BLS registration" },
    { epoch = 2, check = 'eb-certified, reason = "backbone pools certify endorser blocks" },
  ],
}
  | r.Respin
