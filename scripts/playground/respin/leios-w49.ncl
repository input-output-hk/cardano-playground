# Leios respin for rc-2026w49 as deployed on 2026-12-04: Conway PV11 from
# genesis, no BLS keys, the mainnet guardrails in genesis and a constitution
# update in epoch 0. Recorded from docs/historical/leios-spin-up.sh at
# 2acf7d5a and iohk-nix leios-respin-w49 09d646aa.
let r = import "respin.ncl" in
let ada = r.ada in
let base = import "leios-base.ncl" in
base
& {
  label = "rc-2026w49",
  pins = {
    # ouroboros-leios rc-2026w49 flake.lock, input cardano-node-leios (leios-main)
    node = "github:intersectmbo/cardano-node/2d43d1c55d653dcdea665f638d24bc5a5349391a",
    # iohk-nix jl/leios-w36, which the spin-up script fetched with --refresh
    template = "github:input-output-hk/iohk-nix/34f1aeea91128dce356d4a0bb9477ac03942ecf3",
    dijkstra_genesis = {
      flake = "github:input-output-hk/ouroboros-leios/f29ddfb0e04ee76d80a2b95898e36c2fc410f35f",
      path = "testnet/config/dijkstra-genesis.json",
    },
    # iohk-nix leios-respin-w49 "leios: w49 respin changes"
    deployed = { flake = "github:input-output-hk/iohk-nix/09d646aa20116142ddcf3fa3523d06daa113435c", env = "leios" },
  },
  genesis = {
    start_time = "2026-12-03T00:00:00Z",
    start_era | force = 'conway,
    protocol_version | force = { major = 11, minor = 0 },
    # The deployed dijkstra genesis differs from ouroboros-leios rc-2026w49 here.
    overrides.dijkstra = { maxRefScriptSizePerEndorserBlock = 4e6 },
  },
  governance = {
    constitution = {
      script_url | force = "https://book.play.dev.cardano.org/environments/mainnet/guardrails-script.plutus",
      script_file | force = "static/book.play.dev.cardano.org/environments/mainnet/guardrails-script.plutus",
      script_hash | force = "fa24fb305126805cf2164c161d852a0e7330cf988f1fe558cf7d4a64",
    },
    actions | force = [
      {
        kind = 'create-constitution,
        submit_epoch = 0,
        proposal_anchor = {
          url = "ipfs://QmRZmdfn8NwTk3FuETRb6dSETHcjjXVWQ4tAaQdZdmXjNR",
          hash = "c7daaa2335feb2763766c8f7692b9bb4cc5afe1fb440673e885b1d37b96becc6",
        },
        # The guardrails the book documents for dijkstra and preview.
        constitution = {
          anchor_url = "ipfs://bafkreiaj4wrwiqifpgjfqo54jazvmhacsqbjsixm3f4dqnxf2mfkus7aeq",
          anchor_hash = "5360042a33c17f07ddf8f5f86ab6ddbc1c622433fa9e5468c18faea038b3e931",
          script_hash = "e8d81a081e3e04243ceccbce2e05721826a640d6cdc835b8ec502857",
        },
      },
    ],
  },
  funding.centrifuge.count | force = 0,
  # iohk-nix 09d646aa cardano-lib/leios-config.nix
  node_config_overrides = {
    ExperimentalHardForksEnabled = true,
    ExperimentalProtocolsEnabled = true,
    ConsensusMode = "PraosMode",
    EgressBudgetMbps = 250,
    LeiosAdaptiveEndorsements = { Enabled = true },
    PreparedForgingLeadSlots = 1,
    TxSubmissionLogicVersion = "TxSubmissionLogicV2",
    TraceOptions = {
      "Consensus.LeiosKernel" = { severity = "Debug" },
      "Consensus.LeiosPeer" = { severity = "Debug" },
      "LeiosFetch.Remote" = { severity = "Notice" },
      "LeiosNotify.Remote" = { severity = "Notice" },
    },
  },
  milestones = [
    { epoch = 0, check = 'pools-registered, reason = "backbone pools registered, without BLS keys in Conway" },
    { epoch = 0, check = 'bootstrap-pool-retired, reason = "bootstrap pool retirement submitted" },
    { epoch = 0, check = 'cc-hot-keys-authorized, reason = "CC hot keys authorized" },
    { epoch = 0, check = 'drep-registered, reason = "drep-0 registered" },
    { epoch = 0, check = 'cost-models-match, reason = "genesis cost models in effect from epoch 0" },
    # Voted in epoch 0, ratified at the 0/1 boundary, enacted at 1/2.
    { epoch = 2, check = 'constitution-enacted, reason = "the constitution update submitted in epoch 0 is in effect" },
  ],
}
  | r.Respin
