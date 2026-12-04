# What every leios respin shares. A respin file merges this and adds the
# per-respin fields; changing a value here needs `| force` there, so every
# deviation is visible in the respin's own file.
let r = import "respin.ncl" in
let ada = r.ada in
let pool = fun grp letter =>
  {
    name = "%{grp}-bp-%{letter}-1",
    group = grp,
    pledge = ada 10e6,
    cost = ada 170,
    margin = 1.0,
  }
in
{
  env = "leios",
  network_magic = 164,
  genesis = {
    # k = 108 at f = 0.05 is a 6 hr epoch: ~1.2 hrs at 50% partition until
    # ForkTooDeep, 1.8 hrs no-forge tolerance.
    security_param = 108,
    active_slot_coeff = 0.05,
    slot_length_ms = 1000,
    start_era = 'dijkstra,
    protocol_version = { major = 12, minor = 0 },
    genesis_delegate_count = 3,
    supply = { max = ada 45e9, rich_utxo = ada 30e9, bootstrap_delegated = ada 1000 },
    overrides = {
      shelley = { protocolParams = { minPoolCost = 170e6, maxBlockBodySize = 90112 } },
      alonzo = {
        # The cli spells these memory/steps; exUnitsMem/exUnitsSteps parse too,
        # so writing the other spelling would leave both in the file.
        maxBlockExUnits = { memory = 72e6, steps = 20e9 },
        maxTxExUnits = { memory = 16.5e6, steps = 10e9 },
      },
      conway = {
        minFeeRefScriptCostPerByte = 15,
        poolVotingThresholds = {
          committeeNoConfidence = 0.51,
          committeeNormal = 0.51,
          hardForkInitiation = 0.51,
          motionNoConfidence = 0.51,
          ppSecurityGroup = 0.51,
        },
      },
      dijkstra = {},
    },
  },
  cost_models = {
    file = "scripts/cost-models/vanrossem-parameters-pv11-prep.json",
  },
  # Served both rc-2026w49 constitution update anchors with matching hashes on 2026-12-04.
  ipfs_gateway = "https://ipfs.filebase.io",
  pool_network = {
    relay_host = "leios-node.play.dev.cardano.org",
    relay_port = 3001,
    metadata_base_url = "https://pools.play.dev.cardano.org",
  },
  pools = [pool "leios1" "a", pool "leios2" "b", pool "leios3" "c"],
  governance = {
    cc_count = 3,
    committee = {
      min_size = 3,
      # guardrails script maximum
      max_term_epochs = 293,
      threshold = { numerator = 2, denominator = 3 },
    },
    action_lifetime_days = 30,
    drep_deposit = ada 500,
    gov_action_deposit = ada 100e3,
    drep = { delegate_to_pool = "leios1-bp-a-1", voting_power = ada 1e6 },
    constitution = {
      script_url = "https://book.play.dev.cardano.org/environments-pre/leios/guardrails-script.plutus",
      script_file = "static/book.play.dev.cardano.org/environments-pre/leios/guardrails-script.plutus",
      script_hash = "e3172285605e502bde008a7efe2b2eec516958b7bae911947a5c9373",
      anchor_url = "ipfs://bafkreiazhhawe7sjwuthcfgl3mmv2swec7sukvclu3oli7qdyz4uhhuvmy",
      anchor_file = "scripts/playground/respin/anchors/bafkreiazhhawe7sjwuthcfgl3mmv2swec7sukvclu3oli7qdyz4uhhuvmy",
      anchor_hash = "2a61e2f4b63442978140c77a70daab3961b22b12b63b13949a390c097214d1c5",
    },
    actions = [],
  },
  funding = {
    faucet_wallet = {
      address_secret = "secrets/envs/leios/utxo-keys/faucet.addr",
      mnemonic_secret = "secrets/envs/leios/utxo-keys/faucet.mnemonic",
    },
    faucet = { count = 10e3, amount = ada 10000.2 },
    delegation_utxos = { count = 500, amount = ada 10 },
    delegation_accounts = { count = 500, amount = ada 1e6 },
    centrifuge = {
      count = 50e3,
      amount = ada 10e3,
      address_secret = "secrets/groups/leios1/deploy/leios1-centrifuge-a-1-fund.addr",
    },
  },
}
