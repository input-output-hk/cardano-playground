# Leios rc-2026w49 (ouroboros-leios f29ddfb0) as its testnet config describes it: Dijkstra from genesis, BLS keys at first registration. Rehearsed 2026-12-04; not what was deployed, see leios-w49.ncl.
let r = import "respin.ncl" in
(import "leios-base.ncl")
& {
  label = "rc-2026w49-dijkstra",
  pins = {
    # ouroboros-leios rc-2026w49 flake.lock, input cardano-node-leios (leios-main)
    node = "github:intersectmbo/cardano-node/2d43d1c55d653dcdea665f638d24bc5a5349391a",
    # iohk-nix jl/node-11.2 as of 2026-12-04
    template = "github:input-output-hk/iohk-nix/941fbb414f40a76be6b943e63d143f8accabb874",
    # The template dijkstra.json predates rc-2026w49: it has
    # refInputsCostPerMultiAssetPolicy and a 251 parameter PlutusV4 model.
    dijkstra_genesis = {
      flake = "github:input-output-hk/ouroboros-leios/f29ddfb0e04ee76d80a2b95898e36c2fc410f35f",
      path = "testnet/config/dijkstra-genesis.json",
    },
  },
  # ouroboros-leios rc-2026w49 testnet/config/shelley-genesis.json systemStart
  genesis.start_time = "2026-12-04T12:00:00Z",
  # ouroboros-leios rc-2026w49 testnet/config/config.json trace levels
  node_config_overrides = {
    ExperimentalHardForksEnabled = true,
    TraceOptions = {
      "Consensus.LeiosKernel" = { severity = "Info" },
      "Consensus.LeiosPeer" = { severity = "Info" },
      "LeiosFetch.Remote" = { severity = "Notice" },
      "LeiosNotify.Remote" = { severity = "Notice" },
      # Vote messages dominate the log at Debug (rc-2026w49 changelog).
      "LeiosNotify.Remote.Receive.Votes" = { severity = "Silence" },
      "LeiosNotify.Remote.Send.Votes" = { severity = "Silence" },
    },
  },
  milestones = [
    { epoch = 0, check = 'pools-registered, reason = "backbone pools registered with BLS keys in the start epoch" },
    { epoch = 0, check = 'bootstrap-pool-retired, reason = "bootstrap pool retirement submitted" },
    { epoch = 0, check = 'cc-hot-keys-authorized, reason = "CC hot keys authorized" },
    { epoch = 0, check = 'drep-registered, reason = "drep-0 registered" },
    { epoch = 0, check = 'cost-models-match, reason = "genesis cost models in effect from epoch 0" },
    # Rehearsed on rc-2026w49 2026-12-04: pools registered in epoch 0 have their
    # BLS keys in the stake distribution and certify from epoch 2, as in w42.
    # ledger#6310 delays changes to registered pools (BLS rotation, re-registration),
    # not first registrations.
    { epoch = 2, check = 'bls-keys-in-committee, reason = "BLS keys of pools registered in epoch 0 reach the voting committee" },
    { epoch = 2, check = 'eb-certified, reason = "backbone pools certify endorser blocks under the funding load" },
  ],
}
  | r.Respin
