#!/usr/bin/env bash
# shellcheck disable=SC2031,SC2317,SC2155,SC2139

# This script is meant more as a guide than an actual straight executable.
# It requires interactivity with node starts, stops, block synthesis and time feedback.

# Updated for rc-2026w42

# Source bash helper functions
# TODO: Unify the dual approach of alias and default shell bins between bash-fns.sh and nix jobs
source scripts/bash-fns.sh

# Basic cardano environment setup vars and bins:
export USE_SHELL_BINS="true"
LEIOS_PIN=$(jq -r '.nodes[.nodes."cardano-node-leios".inputs."cardano-node-leios"].locked | "github:\(.owner)/\(.repo)/\(.rev)"' flake.lock)

# Aliases required for bash-fns.sh
alias cardano-node="$(nix build -Lv "$LEIOS_PIN#cardano-node" --no-link --print-out-paths)/bin/cardano-node"
alias cardano-cli="$(nix build -Lv "$LEIOS_PIN#cardano-cli" --no-link --print-out-paths)/bin/cardano-cli"
alias db-analyser="$(nix build -Lv "$LEIOS_PIN#db-analyser" --no-link --print-out-paths)/bin/db-analyser"
alias db-immutaliser="$(nix build -Lv "$LEIOS_PIN#project.x86_64-linux.hsPkgs.ouroboros-consensus.components.exes.db-immutaliser" --no-link --print-out-paths)/bin/db-immutaliser"
alias db-synthesizer="$(nix build -Lv "$LEIOS_PIN#db-synthesizer" --no-link --print-out-paths)/bin/db-synthesizer"
alias db-truncater="$(nix build -Lv "$LEIOS_PIN#db-truncater" --no-link --print-out-paths)/bin/db-truncater"

# Alias the pre-release bins as well to ensure consistent bin usage
alias cardano-node-ng=cardano-node
alias cardano-cli-ng=cardano-cli
alias db-analyser-ng=db-analyser
alias db-immutaliser-ng=db-immutaliser
alias db-synthesizer-ng=db-synthesizer
alias db-truncater-ng=db-truncater

# Export the leios bins to subshells where aliases don't work
source scripts/playground/leios-pin.sh

# Expect leios currently at 11.1.0.164
cardano-node --version
cardano-node-ng --version

# Expect leios currently at 11.8.0.0
cardano-cli --version
cardano-cli-ng --version

export DEBUG="true"
export ENV="leios"
export UNSTABLE="true"
export UNSTABLE_LIB="true"
export CARDANO_NODE_NETWORK_ID="164"
export TESTNET_MAGIC="164"
export USE_NODE_CONFIG_BP="false"
export NUM_GENESIS_KEYS="3"
export NUM_CC_KEYS="3"
# Security param:
#   432 for 1 day epoch
#   216 for 12 hr epoch
#   108 for 6 hr epoch
#    54 for 3 hr epoch
#    32 for 2 hr epoch
#
# Security implications:
#   Calculated as (k/f) / 50% until ForkTooDeep (FTD) and 3k/f no-forge tolerance:
#     1 day epoch: ~4.8 hrs at 50% partition until FTD, 7.2 hrs no-forge tolerance
#     12 hr epoch: ~2.4 hrs at 50% partition until FTD, 3.6 hrs no-forge tolerance
#     6 hr epoch:  ~1.2 hrs at 50% partition until FTD, 1.8 hrs no-forge tolerance
export SECURITY_PARAM="108"
export SLOT_LENGTH="1000"

# At 6 hr epochs, there are 4 epochs per day.
# Also consider that after registering pools with BLS keys, at least 2 epoch
# rollovers need to over before leios EBs can be certified
export START_TIME="2026-12-18T00:00:00Z"
export IPFS_GATEWAY_URI="https://ipfs.filebase.io"
export USE_GUARDRAILS="true"
export ERA_CMD=dijkstra

# The node config *must* reflect this PV with appropriate
# `"Test${ERA}HardForkAtEpoch": 0,` up to and including the era's protocol
# version declared here.
export PROTOCOL_VERSION_MAJOR="12"
export PROTOCOL_VERSION_MINOR="0"

# Basic job directory setup vars:
export GENESIS_DIR="workbench/custom"
export DATA_DIR="$GENESIS_DIR/rundir"
export KEY_DIR="$GENESIS_DIR/envs/$ENV"
export CARDANO_NODE_SOCKET_PATH="$DATA_DIR/node.socket"

# Basic pool setup vars:
export CURRENT_KES_PERIOD="0"
export POOL_MARGIN="1.0"
export POOL_METADATA_BASE_URL="https://pools.play.dev.cardano.org"
export POOL_RELAY="$ENV-node.play.dev.cardano.org"
export POOL_RELAY_PORT="3001"
# For now, faucet will be (addnl 500k for fire load tests if needed):
#   10000200000 lovelace (10k ADA) funding utxos @ 10000 count,
#   1000000000000 (1M ADA) Faucet delegation,
export FAUCET_DELEGATION="1000000000000"
#   10000000 (10 ADA) delegation UTxO @ 500 count for up to 500 SPO delegations

# For stability, our pool pledge will be 10M ADA
export POOL_PLEDGE="10000000000000"
export USE_BLS="true"

# Basic secrets setup vars:
export BULK_CREDS="$GENESIS_DIR/bulk.creds.all.json"
export CC_DIR="$KEY_DIR/cc-keys"
export DREP_DIR="$KEY_DIR/drep"
export PAYMENT_KEY="$KEY_DIR/utxo-keys/rich-utxo"
export USE_ENCRYPTION="false"
export USE_DECRYPTION="false"

# Modified vars from default values specific to the new network:
export DREP_DEPOSIT="500000000"
export GOV_ACTION_DEPOSIT="100000000000"
export VOTING_POWER="1000000000000"

# Dijkstra constitution specifics for genesis file embedding
# Use a CAP supplied constitution copy.
#
# curl -fsSL https://cap-portal-api.onrender.com/constitution/cap-12-proposed.md \
#  | jq -ej '.content' > constitution-dijkstra-cap-12-v11.md
export SCRIPT_FILE="$PWD/docs/environments-pre/leios/guardrails-script.plutus"
# export SCRIPT_FILE_URL="https://book.play.dev.cardano.org/environments-pre/leios/guardrails-script.plutus"
export CONSTITUTION_ANCHOR_DATAHASH="40af0e9af3ab5fc5f10fa36bf4b15a627de186347efa0f420c8c4f96a4062fdd"
export CONSTITUTION_ANCHOR_URL="ipfs://bafkreigl5aesgduqv4zmx6cl6tmo6bi3d4e322bbzoacy6esldx4n4szmi"
export CONSTITUTION_SCRIPT="e623a8691d4dbff81fac6c1c231d0482f1f20a9e6afe4d021b104977"

# New Leios required env vars:
# The old leios at 10.5.1 glibc required faketime adjustment.
# The new leios remake at 11.1.0 does not require faketime glibc adjustment.
# export FAKETIME_FLAKE="github:nixos/nixpkgs/nixos-23.05"

# Leios is now rebased on 11.3.0 so take the latest testnet-template.
export TEMPLATE_DIR="$(nix eval --raw --impure --expr "let f = builtins.getFlake \"github:input-output-hk/iohk-nix/jl/node-11.3\"; in f.outPath")/cardano-lib/testnet-template"

nix run .#job-gen-custom-node-config-data-ng

# Create the network backbone pools
POOL_NAMES="${ENV}1-bp-a-1" \
STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}1" \
nix run .#job-create-stake-pool-keys

POOL_NAMES="${ENV}2-bp-b-1" \
STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}2" \
nix run .#job-create-stake-pool-keys

POOL_NAMES="${ENV}3-bp-c-1" \
STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}3" \
nix run .#job-create-stake-pool-keys

# w51 accepts [opcert, VRF, KES] with an optional fourth BLS signing key per pool.
(
  set -euo pipefail
  tmp=$(mktemp "$BULK_CREDS.XXXXXX")
  trap 'rm -f -- "$tmp"' EXIT

  bulk_entry() {
    local files=("$1" "$2" "$3")
    if [[ -f "$4" ]]; then
      files+=("$4")
    fi
    jq -se --argjson count "${#files[@]}" '
      if length == $count and all(.[]; .cborHex | length > 0)
         and ($count == 3 or (.[3].type | startswith("BlsSigningKey")))
      then . else error("Invalid bulk credential entry for " + input_filename) end
    ' "${files[@]}"
  }

  {
    bulk_entry "$KEY_DIR/bootstrap-pool/"{opcert.cert,vrf.skey,kes.skey,bls.skey}
    for pool in "${ENV}1-bp-a-1" "${ENV}2-bp-b-1" "${ENV}3-bp-c-1"; do
      prefix="$GENESIS_DIR/groups/${pool%%-bp-*}/deploy/$pool"
      bulk_entry "$prefix"{.opcert,-vrf.skey,-kes.skey,-bls.skey}
    done
  } | jq -s . > "$tmp"
  chmod 600 "$tmp"
  mv -f -- "$tmp" "$BULK_CREDS"
)

# This is to adjust the starting conway genesis file to match preview closely
# without having to parameterize the nix job-gen-custom-node-config-data-ng
# helper extensively. Our starting genesis is still customized slightly with
# committeeMinSize at 3 and committeeMaxTerm length at the guardrails maximum.
jq -S '. += {
  "govActionDeposit": 100000000000,
  "minFeeRefScriptCostPerByte": 15,
  "poolVotingThresholds": {
    "committeeNoConfidence": 0.51,
    "committeeNormal": 0.51,
    "hardForkInitiation": 0.51,
    "motionNoConfidence": 0.51,
    "ppSecurityGroup": 0.51
  }
}' < "$DATA_DIR/conway-genesis.json" | sponge "$DATA_DIR/conway-genesis.json"

# Adjust shelley genesis to set minPoolCost and maxBlockBodySize to current
# network standards.
jq -S '.protocolParams += {
  "minPoolCost": 170000000,
  "maxBlockBodySize": 90112
}' < "$DATA_DIR/shelley-genesis.json" | sponge "$DATA_DIR/shelley-genesis.json"

# Adjust alonzo genesis to include to set execution unit limits and cost models
# to van Rossem network standard.
jq -S --slurpfile costModels scripts/cost-models/vanrossem-parameters-pv11-prep.json '. += {
  "maxBlockExUnits": {
    "exUnitsMem": 72000000,
    "exUnitsSteps": 20000000000
  },
  "maxTxExUnits": {
    "exUnitsMem": 16500000,
    "exUnitsSteps": 10000000000
  }
}
| .extraConfig.costModels = $costModels[0]' < "$DATA_DIR/alonzo-genesis.json" | sponge "$DATA_DIR/alonzo-genesis.json"

# Shim the node config as needed.
# This will require:
#   - Add leios specific config and tracing options
#   - Snapshot interval is generally good at 40*k
#
jq -S --argjson snapInterval "$((40 * SECURITY_PARAM))" \
  '.ExperimentalHardForksEnabled = true
  | .LedgerDB.Snapshots.SnapshotInterval = $snapInterval
  | .TestDijkstraHardForkAtEpoch = 0
  | .EgressBudgetMbps = 250
  | .LeiosAdaptiveEndorsements.Enabled = true
  | .PreparedForging = true
  | .TxSubmissionLogicVersion = "TxSubmissionLogicV2"
  | del(.PreparedForgingLeadSlots, .TraceOptions["Consensus.LeiosKernel"], .TraceOptions["Consensus.LeiosPeer"])
  | .TraceOptions[""].backends |= map(if startswith("Stdout ") then "Stdout MachineFormat" else . end)
  | .TraceOptions += {
      "ChainDB.AddBlockEvent.AddedToCurrentChain": {"detail": "DDetailed"},
      "ChainDB.AddBlockEvent.SwitchedToAFork": {"detail": "DDetailed"},
      "Leios": {"severity": "Info"},
      "Leios.VoteState.VoteAdded": {"severity": "Debug"},
      "LeiosDB": {"severity": "Debug"},
      "LeiosFetch.Client": {"severity": "Debug"},
      "LeiosFetch.Remote": {"severity": "Notice"},
      "LeiosFetch.Server": {"severity": "Debug"},
      "LeiosNotify.Remote": {"severity": "Notice"},
      "LeiosNotify.Remote.Receive.BlockAnnouncement": {"severity": "Debug"}
    }' \
  "$DATA_DIR/node-config.json" \
  | sponge "$DATA_DIR/node-config.json"

# Update genesis hashes in node config after modifying the genesis files.
#
# NOTE - Forking directly into dijkstra locks in the format of the genesis file.
# If it needs to be changed, change it now!!!
HASH_CONWAY=$(cardano-cli latest genesis hash --genesis "$DATA_DIR/conway-genesis.json")
HASH_SHELLEY=$(cardano-cli latest genesis hash --genesis "$DATA_DIR/shelley-genesis.json")
HASH_ALONZO=$(cardano-cli latest genesis hash --genesis "$DATA_DIR/alonzo-genesis.json")
HASH_DIJKSTRA=$(cardano-cli latest genesis hash --genesis "$DATA_DIR/dijkstra-genesis.json")
jq --sort-keys \
  --arg hashConway "$HASH_CONWAY" \
  --arg hashShelley "$HASH_SHELLEY" \
  --arg hashAlonzo "$HASH_ALONZO" \
  --arg hashDijkstra "$HASH_DIJKSTRA" \
  '. += {
    ConwayGenesisHash: $hashConway,
    ShelleyGenesisHash: $hashShelley,
    AlonzoGenesisHash: $hashAlonzo,
    DijkstraGenesisHash: $hashDijkstra,
  }' \
  < "$DATA_DIR/node-config.json" \
  | sponge "$DATA_DIR/node-config.json"

# At this point interactivity will be required.
# This script will exit and the remainder can be executed interactivity using
# the following as a guide.
exit 0

# Start the node 30 seconds before the chain is scheduled to start forging.
# Note that if you run older versions of node, the libfaketime will need to
# match the glibc version.
run-node-faketime "$(date -u -d "$START_TIME - 30 seconds" "+%Y-%m-%dT%H:%M:%SZ")" | tee -a node-leios.log

# Continue operations in another shell window.
# Source the same bash helper functions given above in the new window.
# Export all the same env vars given above in the new window.

# Note: This defaults to 10M ADA pool pledge; see note above

# Examine pool state with:
#   cardano-cli query pool-state --all-stake-pools
echo "Registering stake pools..."
POOL_NAMES="${ENV}1-bp-a-1" \
  STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}1" \
  nix run .#job-register-stake-pools
wait-for-mempool

POOL_NAMES="${ENV}1-bp-a-1" \
  STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}1" \
  nix run .#job-delegate-rewards-stake-key
wait-for-mempool

POOL_NAMES="${ENV}2-bp-b-1" \
  STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}2" \
  nix run .#job-register-stake-pools
wait-for-mempool

POOL_NAMES="${ENV}2-bp-b-1" \
  STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}2" \
  nix run .#job-delegate-rewards-stake-key
wait-for-mempool

POOL_NAMES="${ENV}3-bp-c-1" \
  STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}3" \
  nix run .#job-register-stake-pools
wait-for-mempool

POOL_NAMES="${ENV}3-bp-c-1" \
  STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}3" \
  nix run .#job-delegate-rewards-stake-key
wait-for-mempool

# Retire the bootstrap pool.
#
# If the bootstrap pool is not retired, an extra UTxO will need to be sent to the
# rich address for collateral UTxO input in subsequent Txs.  Also, some quirky
# behavior was noted with genesis embedded pools in prior node versions.  By
# retiring the bootstrap pool and keeping the new backbone pools as the primary
# forgers, we avoid any residual unexpected edge cases.
BOOTSTRAP_POOL_DIR="$KEY_DIR/bootstrap-pool" \
  RICH_KEY="$KEY_DIR/utxo-keys/rich-utxo" \
  nix run .#job-retire-bootstrap-pool
wait-for-mempool

# Authorize the constitutional committee hot keys
# Examine cc state with:
#   cardano-cli dijkstra query committee-state
for i in $(seq 1 "$NUM_CC_KEYS"); do
  echo "Authorizing CC$i member's hot credentials..."
  INDEX="$i" \
    nix run .#job-register-cc
  wait-for-mempool
  echo
done

# Examine drep state with:
#   cardano-cli dijkstra query drep-state --all-dreps
echo "Creating and registering drep-0"
export POOL_DELEG_ID=$(cat "$GENESIS_DIR/groups/${ENV}1/no-deploy/${ENV}1-bp-a-1-pool.id")
INDEX="0" \
  STAKE_DEPOSIT="2000000" \
  nix run .#job-register-drep
wait-for-mempool

# Verify the proper cost model is in effect starting in epoch 0 as expected.
# Only plutus v4 is expected to differ as van Rossem only had plutus v3
vi -d \
  <(jq -S < scripts/cost-models/vanrossem-parameters-pv11-prep.json) \
  <(cardano-cli query protocol-parameters | jq -S .costModels)

# Plutus v4 can be checked with:
vi -d \
  <(jq -S .plutusV4CostModel < workbench/custom/rundir/dijkstra-genesis.json) \
  <(cardano-cli query protocol-parameters | jq -S .costModels.PlutusV4)

# OPTIONAL: Test a pparams update to exercise a new guardrails script prior to live network push
# echo "Submitting a Dijkstra protocol parameters update action..."
# PROPOSAL_ARGS=("--max-endorser-block-txs-size" "3000000" "--max-endorser-block-references-size" "300000")
# ACTION="create-protocol-parameters-update" \
#   STAKE_KEY="$GENESIS_DIR/groups/${ENV}1/no-deploy/${ENV}1-bp-a-1-owner-stake" \
#   nix run .#job-submit-gov-action -- "${PROPOSAL_ARGS[@]}"
# wait-for-mempool
#
# export ACTION_TX_ID=$(
#   cardano-cli dijkstra query gov-state --testnet-magic "$TESTNET_MAGIC" \
#     | jq -r '.proposals | map(select(.proposalProcedure.govAction.tag == "ParameterChange")) | .[0].actionId.txId'
# )
#
# for i in $(seq 1 "$NUM_CC_KEYS"); do
#   echo "Submitting the CC$i vote for the pparams update..."
#   DECISION=yes \
#     ROLE=cc \
#     VOTE_KEY="$CC_DIR/cc-$i-hot" \
#     nix run .#job-submit-vote
#   wait-for-mempool
#   echo
# done
#
# echo "Submitting the drep-0 vote for the pparams update..."
#   DECISION=yes \
#   ROLE=drep \
#   VOTE_KEY="$DREP_DIR/drep-0" \
#   nix run .#job-submit-vote
# wait-for-mempool
#
# echo "Submitting the pool 1 vote for the pparams update..."
# DECISION=yes \
#   ROLE=spo \
#   VOTE_KEY="$GENESIS_DIR/groups/${ENV}1/no-deploy/${ENV}1-bp-a-1-cold" \
#   nix run .#job-submit-vote
# wait-for-mempool
#
# echo "Submitting the pool 2 vote for the pparams update..."
# DECISION=yes \
#   ROLE=spo \
#   VOTE_KEY="$GENESIS_DIR/groups/${ENV}2/no-deploy/${ENV}2-bp-b-1-cold" \
#   nix run .#job-submit-vote
# wait-for-mempool
#
# echo "Submitting the pool 3 vote for the pparams update..."
# DECISION=yes \
#   ROLE=spo \
#   VOTE_KEY="$GENESIS_DIR/groups/${ENV}3/no-deploy/${ENV}3-bp-c-1-cold" \
#   nix run .#job-submit-vote
# wait-for-mempool
#
# # Let a few blocks forge and then obtain slotsToEpochEnd from `cardano-cli latest query tip`
# # Start 1m before epoch 1
# echo "Synthesize blocks until just before the pparams update ratifies, epoch 3"
# synth-slots $((16460 - 60))
# run-node-faketime "$(date -u -d "$START_TIME + 6 hours - 1 minute" "+%Y-%m-%dT%H:%M:%SZ")"
#
# # After the epoch rollover into epoch 1, verify there are new future protocol parameters:
# cardano-cli latest query gov-state | jq '.futurePParams'
#
# # Let a few blocks forge and then obtain slotsToEpochEnd from `cardano-cli latest query tip`
# # Start 1m before epoch 2
# echo "Synthesize blocks until just before the Dijkstra hard fork enacts, epoch 4"
# synth-slots $((21502 - 60))
# run-node-faketime "$(date -u -d "$START_TIME + 12 hours - 1 minute" "+%Y-%m-%dT%H:%M:%SZ")"
#
# # After the epoch rollover into epoch 2, verify the Dijkstra protocol parameters have enacted:
# cardano-cli query protocol-parameters

# Let a few blocks forge and then obtain slotsToEpochEnd from `cardano-cli latest query tip`
# Synthesize epochs until leios certification by the backbone pools is possible
# and then confirm with faucet and centrifuge fill transactions.
#
# Check leios committee state with:
#   cardano-cli dijkstra query leios-committee
#
# Allow forging 2 epochs before pushing to the live network so that leios EB
# certification is not delayed.  Note that this would not be required for a dijkstra only respin.
echo "Synthesize blocks until just before epoch 1"
synth-slots $((21154 - 60))
run-node-faketime "$(date -u -d "$START_TIME + 6 hours - 1 minute" "+%Y-%m-%dT%H:%M:%SZ")" | tee -a node-leios.log

echo "Synthesize blocks until just before epoch 2"
synth-slots $((21568 - 60))
run-node-faketime "$(date -u -d "$START_TIME + 12 hours - 1 minute" "+%Y-%m-%dT%H:%M:%SZ")" | tee -a node-leios.log

# If switching to a bulk bls key load and direct timestamp start is required, do:
# run-node-faketime "2026-10-18T12:12:02Z" | tee -a node-leios.log

# Fill the faucet and centrifuge
FAUCET_MNEMONIC=$(just sops-decrypt-binary secrets/envs/"$ENV"/utxo-keys/faucet.mnemonic)
FAUCET_ADDR=$(just sops-decrypt-binary secrets/envs/"$ENV"/utxo-keys/faucet.addr)
UTXO_NUM="10000"
jq -nc --arg addr "$FAUCET_ADDR" --argjson n "$UTXO_NUM" \
  '[range($n) | { ($addr): 10000200000 }]'  | jq '.' > rewards.json

NOMENU=true scripts/distribute.py \
  --testnet-magic "$TESTNET_MAGIC" \
  --signing-key-file "$PAYMENT_KEY.skey" \
  --address "$(cat "$PAYMENT_KEY.addr")" \
  --payments-json rewards.json

cardano-cli debug transaction view --tx-file tx-payments-0-99.txsigned | less

# shellcheck disable=SC2045
for i in $(ls -tr1 tx-payments*.txsigned); do
  echo "Submitting: $i"
  cardano-cli latest transaction submit --tx-file "$i"
  echo
done

watch cardano-cli query tx-mempool info
cardano-cli query utxo --address "$FAUCET_ADDR" | jq length
rm ./*.{txsigned,txbody}

# Sundae faucet UTxO
UTXO_NUM="10000"
jq -nc --arg addr "$FAUCET_ADDR" --argjson n "$UTXO_NUM" \
  '[range($n) | { ($addr): 50200000 }]'  | jq '.' > rewards.json

NOMENU=true scripts/distribute.py \
  --testnet-magic "$TESTNET_MAGIC" \
  --signing-key-file "$PAYMENT_KEY.skey" \
  --address "$(cat "$PAYMENT_KEY.addr")" \
  --payments-json rewards.json

cardano-cli debug transaction view --tx-file tx-payments-0-99.txsigned | less

# shellcheck disable=SC2045
for i in $(ls -tr1 tx-payments*.txsigned); do
  echo "Submitting: $i"
  cardano-cli latest transaction submit --tx-file "$i"
  echo
done

watch cardano-cli query tx-mempool info
cardano-cli query utxo --address "$FAUCET_ADDR" | jq length
rm ./*.{txsigned,txbody}

UTXO_NUM="500"
jq -nc --arg addr "$FAUCET_ADDR" --argjson n "$UTXO_NUM" \
  '[range($n) | { ($addr): 10000000 }]'  | jq '.' > delegation.json

NOMENU=true scripts/distribute.py \
  --testnet-magic "$TESTNET_MAGIC" \
  --signing-key-file "$PAYMENT_KEY.skey" \
  --address "$(cat "$PAYMENT_KEY.addr")" \
  --payments-json delegation.json

cardano-cli debug transaction view --tx-file tx-payments-0-99.txsigned | less

# shellcheck disable=SC2045
for i in $(ls -tr1 tx-payments*.txsigned); do
  echo "Submitting: $i"
  cardano-cli latest transaction submit --tx-file "$i"
  echo
done

watch cardano-cli query tx-mempool info
cardano-cli query utxo --address "$FAUCET_ADDR" | jq length
rm ./*.{txsigned,txbody}

# Setup the faucet stakepool delegation
NOMENU=true scripts/setup-delegation-accounts.py \
  --testnet-magic "$TESTNET_MAGIC" \
  --signing-key-file "$PAYMENT_KEY.skey" \
  --wallet-mnemonic <(echo "$FAUCET_MNEMONIC") \
  --num-accounts 500 \
  --delegation-amount "$FAUCET_DELEGATION"

watch cardano-cli query tx-mempool info
cardano-cli dijkstra query utxo --whole-utxo | fx
rm ./*.{txsigned,txbody}

# Centrifuge
#
CENTRIFUGE_ADDR=$(just sops-decrypt-binary secrets/groups/leios1/deploy/leios1-centrifuge-a-1-fund.addr)
ln -sf "$(realpath workbench/custom/rundir/node.socket)" /tmp/cardano-node.sock
export CARDANO_NODE_SOCKET_PATH="/tmp/cardano-node.sock"
NOMENU=true scripts/playground/fund-centrifuge.nu send-funds \
  --funding-address-secret "$PAYMENT_KEY.addr" \
  --funding-signing-key-secret "$PAYMENT_KEY.skey" \
  --destination-address-secret <(echo "$CENTRIFUGE_ADDR") \
  --testnet-magic "$TESTNET_MAGIC" \
  --utxo-count 50000 \
  --utxo-lovelace 10000000000

watch cardano-cli query tx-mempool info
cardano-cli query utxo --address "$CENTRIFUGE_ADDR" | jq length

# Note the current point of the chain; take a backup if desired.
# ❯ cardano-cli query tip
# {
#     "block": 17202,
#     "epoch": 4,
#     "era": "Dijkstra",
#     "hash": "d2f4899ad317b2a1a68e1e276fbad65d2f4fd9f57d94378b78418ad535f2e254",
#     "slot": 345726,
#     "slotInEpoch": 126,
#     "slotsToEpochEnd": 86274,
#     "syncProgress": "93.34"
# }

# Continuing playing the chain at an accelerated rate (100x in this example)
# until the chain is a bit ahead of realtime to allow for seamless transfer.
#
# The datetime provided in the command is the timepoint your want to start
# accelerated forging.
# faketime-fast-at "2026-06-01T23:55:00Z" "100"

# Calculate slots to realtime + offset and synthesize:
# Datetime of last logline converted to timestamp
# [2026-10-18 12:25:29.0034Z]
date -d '2026-12-18T14:01:01Z' +%s
1797602461

# Target realtime + offset to migrate state to remote machines
date -d '2026-12-18T16:30:00Z' +%s
1797611400

# Slots to synth:
echo $((1797611400 - 1797602461))
8939

synth-slots 8939

# Test slightly before the target tip and verify the tip is there by seeing
# `current tip is in the future` msgs.
run-node-faketime "2026-12-18T16:25:00Z"

# Migrate state to remote target(s) and continue the respin.
