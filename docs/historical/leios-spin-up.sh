#!/usr/bin/env bash
# shellcheck disable=SC2031,SC2317,SC2155,SC2139

# This script is meant more as a guide than an actual straight executable.
# It requires interactivity with node starts, stops, block synthesis and time feedback.

# Updated for leios-prototype-2026w49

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
alias db-analyser-ng=db-immutaliser
alias db-synthesizer-ng=db-synthesizer
alias db-truncater-ng=db-truncater

# Export the leios bins to subshells where aliases don't work
source scripts/playground/leios-pin.sh

# Expect leios currently at 11.3.0.164
cardano-node --version
cardano-node-ng --version

# Expect leios currently at 11.7.0.0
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
export START_TIME="2026-12-03T00:00:00Z"
export IPFS_GATEWAY_URI="https://ipfs.filebase.io"
export USE_GUARDRAILS="true"
export ERA_CMD=conway

# The node config *must* reflect this PV with appropriate
# `"Test${ERA}HardForkAtEpoch": 0,` up to and including the era's protocol
# version declared here.
export PROTOCOL_VERSION_MAJOR="11"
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
# For now, faucet will be:
#   10000200000 lovelace (10k ADA) funding utxos @ 5000 count,
#   1000000000000 (1M ADA) Faucet delegation,
export FAUCET_DELEGATION="1000000000000"
#   10000000 (10 ADA) delegation UTxO @ 500 count for 500 SPO delegations

# For stability, our pool pledge will be 10M ADA
export POOL_PLEDGE="10000000000000"
export USE_BLS="false"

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

# Conway constitution specifics for genesis file embedding
# Use a final constitution copy from mainnet to indicate when we are no longer using an interim constitution.
export SCRIPT_FILE_URL="https://book.play.dev.cardano.org/environments/mainnet/guardrails-script.plutus"
export CONSTITUTION_ANCHOR_DATAHASH="2a61e2f4b63442978140c77a70daab3961b22b12b63b13949a390c097214d1c5"
export CONSTITUTION_ANCHOR_URL="ipfs://bafkreiazhhawe7sjwuthcfgl3mmv2swec7sukvclu3oli7qdyz4uhhuvmy"
export CONSTITUTION_SCRIPT="fa24fb305126805cf2164c161d852a0e7330cf988f1fe558cf7d4a64"

# New Leios required env vars:
# The old leios at 10.5.1 glibc required faketime adjustment.
# The new leios remake at 11.1.0 does not require faketime glibc adjustment.
# export FAKETIME_FLAKE="github:nixos/nixpkgs/nixos-23.05"

# Leios is now rebased on 11.1.0 so take the latest testnet-template.
export TEMPLATE_DIR="$(nix eval --refresh --raw --impure --expr "let f = builtins.getFlake \"github:input-output-hk/iohk-nix/jl/leios-w36\"; in f.outPath")/cardano-lib/testnet-template"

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

BOOTSTRAP_CREDS=$(cat "$KEY_DIR"/bootstrap-pool/bulk.creds.bootstrap.json)
(
  jq -r '.[]' <<< "$BOOTSTRAP_CREDS"
  jq -r '.[]' <<< "$(cat "$GENESIS_DIR/groups/${ENV}1/no-deploy/bulk.creds.pools.json")"
  jq -r '.[]' <<< "$(cat "$GENESIS_DIR/groups/${ENV}2/no-deploy/bulk.creds.pools.json")"
  jq -r '.[]' <<< "$(cat "$GENESIS_DIR/groups/${ENV}3/no-deploy/bulk.creds.pools.json")"
) | jq -s > "$BULK_CREDS"

# This is to adjust the starting conway genesis to match preview closely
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
# If forking directly to Dijkstra, the following will need to be added:
#   - | .TestDijkstraHardForkAtEpoch = 0
#
jq -S --argjson snapInterval "$((40 * SECURITY_PARAM))" \
  '.ExperimentalHardForksEnabled = true
  | .LedgerDB.Snapshots.SnapshotInterval = $snapInterval
  | .TraceOptions *= {
      "Consensus.LeiosKernel": {"maxFrequency": 0, "severity": "Debug"},
      "Consensus.LeiosPeer": {"maxFrequency": 0, "severity": "Debug"},
      "LeiosFetch.Remote": {"maxFrequency": 0, "severity": "Debug"},
      "LeiosNotify.Remote": {"maxFrequency": 0, "severity": "Debug"}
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
run-node-faketime "$(date -u -d "$START_TIME - 30 seconds" "+%Y-%m-%dT%H:%M:%SZ")"

# Continue operations in another shell window.
# Source the same bash helper functions given above in the new window.
# Export all the same env vars given above in the new window.

# Note: This defaults to 10M ADA pool pledge; see note above
echo "Registering stake pools..."
POOL_NAMES="${ENV}1-bp-a-1" \
  STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}1" \
  ERA_CMD="conway" \
  nix run .#job-register-stake-pools
wait-for-mempool

POOL_NAMES="${ENV}1-bp-a-1" \
  STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}1" \
  ERA_CMD="conway" \
  nix run .#job-delegate-rewards-stake-key
wait-for-mempool

POOL_NAMES="${ENV}2-bp-b-1" \
  STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}2" \
  ERA_CMD="conway" \
  nix run .#job-register-stake-pools
wait-for-mempool

POOL_NAMES="${ENV}2-bp-b-1" \
  STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}2" \
  ERA_CMD="conway" \
  nix run .#job-delegate-rewards-stake-key
wait-for-mempool

POOL_NAMES="${ENV}3-bp-c-1" \
  STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}3" \
  ERA_CMD="conway" \
  nix run .#job-register-stake-pools
wait-for-mempool

POOL_NAMES="${ENV}3-bp-c-1" \
  STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}3" \
  ERA_CMD="conway" \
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
#   cardano-cli latest query committee-state
for i in $(seq 1 "$NUM_CC_KEYS"); do
  echo "Authorizing CC$i member's hot credentials..."
  INDEX="$i" \
    nix run .#job-register-cc
  wait-for-mempool
  echo
done

# Examine drep state with:
#   cardano-cli latest query drep-state --all-dreps
echo "Creating and registering drep-0"
export POOL_DELEG_ID=$(cat "$GENESIS_DIR/groups/${ENV}1/no-deploy/${ENV}1-bp-a-1-pool.id")
INDEX="0" \
  STAKE_DEPOSIT="2000000" \
  nix run .#job-register-drep
wait-for-mempool

# Verify the proper cost model is in effect starting in epoch 0 as expected.
vi -d \
  <(jq -S < scripts/cost-models/vanrossem-parameters-pv11-prep.json) \
  <(cardano-cli query protocol-parameters | jq -S .costModels)

echo "Submitting a constitution update governance action..."
PROPOSAL_ARGS=(
  "--constitution-url" "ipfs://bafkreiaj4wrwiqifpgjfqo54jazvmhacsqbjsixm3f4dqnxf2mfkus7aeq"
  "--constitution-hash" "5360042a33c17f07ddf8f5f86ab6ddbc1c622433fa9e5468c18faea038b3e931"
  "--constitution-script-hash" "e8d81a081e3e04243ceccbce2e05721826a640d6cdc835b8ec502857"
)
env -u USE_GUARDRAILS \
  ACTION="create-constitution" \
    PROPOSAL_URL='ipfs://QmRZmdfn8NwTk3FuETRb6dSETHcjjXVWQ4tAaQdZdmXjNR' \
    PROPOSAL_HASH='c7daaa2335feb2763766c8f7692b9bb4cc5afe1fb440673e885b1d37b96becc6' \
    STAKE_KEY="$GENESIS_DIR/groups/${ENV}1/no-deploy/${ENV}1-bp-a-1-owner-stake" \
    nix run .#job-submit-gov-action -- "${PROPOSAL_ARGS[@]}"
wait-for-mempool

export ACTION_TX_ID=$(
  cardano-cli latest query gov-state --testnet-magic "$TESTNET_MAGIC" \
    | jq -r '.proposals | map(select(.proposalProcedure.govAction.tag == "NewConstitution")) | .[0].actionId.txId'
)

for i in $(seq 1 "$NUM_CC_KEYS"); do
  echo "Submitting the CC$i vote for the cost model..."
    DECISION=yes \
    ROLE=cc \
    VOTE_KEY="$CC_DIR/cc-$i-hot" \
    nix run .#job-submit-vote
  wait-for-mempool
  echo
done

# REQUIRED if starting in PV10 or later
echo "Submitting the drep-0 vote for the parameter update..."
  DECISION=yes \
  ROLE=drep \
  VOTE_KEY="$DREP_DIR/drep-0" \
  nix run .#job-submit-vote
wait-for-mempool

# Let a few blocks forge and then obtain slotsToEpochEnd from `cardano-cli latest query tip`
# Start 1m before epoch 1
echo "Synthesize blocks until just before the cost model proposal ratifies, epoch 1"
synth-slots $((20527 - 60))
run-node-faketime "$(date -u -d "$START_TIME + 6 hours - 1 minute" "+%Y-%m-%dT%H:%M:%SZ")"

# After the epoch rollover into epoch 1, inspect the gov-state
cardano-cli latest query gov-state

# Check that the cost model is unchanged
icdiff <(cardano-cli query protocol-parameters |jq .costModels) scripts/cost-models/vanrossem-parameters-pv11-prep.json

# Let a few blocks forge and then obtain slotsToEpochEnd from `cardano-cli latest query tip`
echo "Synthesize blocks until realtime plus desired offset"
# This brings us to epoch 1 + 1 = 2
synth-slots $((21502 - 60))
run-node-faketime "$(date -u -d "$START_TIME + 12 hours - 1 minute" "+%Y-%m-%dT%H:%M:%SZ")"

# After the epoch rollover into epoch 2, query the current constitution
cardano-cli latest query constitution

# Verify the protocol parameters are what is desired, example:
icdiff \
  <(jq -S < scripts/cost-models/vanrossem-parameters-pv11-prep.json) \
  <(cardano-cli query protocol-parameters | jq .costModels)

# echo "Submitting a Dijkstra hard fork action..."
# PROPOSAL_ARGS=(
#   "--protocol-major-version" "12"
#   "--protocol-minor-version" "0"
# )
# env -u USE_GUARDRAILS \
#   ACTION="create-hardfork" \
#   STAKE_KEY="$GENESIS_DIR/groups/${ENV}1/no-deploy/${ENV}1-bp-a-1-owner-stake" \
#   nix run .#job-submit-gov-action -- "${PROPOSAL_ARGS[@]}"
# 
# export ACTION_TX_ID=$(
#   cardano-cli latest query gov-state --testnet-magic "$TESTNET_MAGIC" \
#     | jq -r '.proposals | map(select(.proposalProcedure.govAction.tag == "HardForkInitiation")) | .[0].actionId.txId'
# )
# 
# for i in $(seq 1 "$NUM_CC_KEYS"); do
#   echo "Submitting the CC$i vote for the cost model..."
#     DECISION=yes \
#     ROLE=cc \
#     VOTE_KEY="$CC_DIR/cc-$i-hot" \
#     nix run .#job-submit-vote
#   wait-for-mempool
#   echo
# done
# 
# # REQUIRED if starting in PV10 or later
# echo "Submitting the drep-0 vote for the parameter update..."
#   DECISION=yes \
#   ROLE=drep \
#   VOTE_KEY="$DREP_DIR/drep-0" \
#   nix run .#job-submit-vote
# wait-for-mempool
# 
# echo "Submitting the pool 1 vote for the Dijkstra hard fork update..."
# DECISION=yes \
#   ROLE=spo \
#   VOTE_KEY="$GENESIS_DIR/groups/${ENV}1/no-deploy/${ENV}1-bp-a-1-cold" \
#   nix run .#job-submit-vote
# wait-for-mempool
# 
# echo "Submitting the pool 2 vote for the Dijkstra hard fork update..."
# DECISION=yes \
#   ROLE=spo \
#   VOTE_KEY="$GENESIS_DIR/groups/${ENV}2/no-deploy/${ENV}2-bp-b-1-cold" \
#   nix run .#job-submit-vote
# wait-for-mempool
# 
# echo "Submitting the pool 3 vote for the Dijkstra hard fork update..."
# DECISION=yes \
#   ROLE=spo \
#   VOTE_KEY="$GENESIS_DIR/groups/${ENV}3/no-deploy/${ENV}3-bp-c-1-cold" \
#   nix run .#job-submit-vote
# wait-for-mempool
# 
# # Let a few blocks forge and then obtain slotsToEpochEnd from `cardano-cli latest query tip`
# # Start 1m before epoch 3
# echo "Synthesize blocks until just before the cost model proposal ratifies, epoch 3"
# synth-slots $((20453 - 60))
# run-node-faketime "$(date -u -d "$START_TIME + 18 hours - 1 minute" "+%Y-%m-%dT%H:%M:%SZ")"
# 
# # After the epoch rollover into epoch 3, inspect the gov-state
# cardano-cli latest query protocol-params
# cardano-cli latest query gov-state | jq '.futurePParams.contents.protocolVersion'
# 
# # Check that the cost model is unchanged
# icdiff <(cardano-cli query protocol-parameters |jq .costModels) scripts/cost-models/vanrossem-parameters-pv11-prep.json
# 
# # Let a few blocks forge and then obtain slotsToEpochEnd from `cardano-cli latest query tip`
# echo "Synthesize blocks until realtime plus desired offset"
# # This brings us to epoch 3 + 1 = 4
# synth-slots $((21167 - 60))
# run-node-faketime "$(date -u -d "$START_TIME + 24 hours - 1 minute" "+%Y-%m-%dT%H:%M:%SZ")"
# 
# # Verify that we are now in PV12
# cardano-cli query protocol-parameters |jq .protocolVersion
# 
# # Create BLS keys for each pool
# POOL_NAMES="${ENV}1-bp-a-1" \
#   STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}1" \
#   ERA_CMD="dijkstra" \
#   nix run .#job-create-stake-pool-bls-keys
# 
# POOL_NAMES="${ENV}2-bp-b-1" \
#   STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}2" \
#   ERA_CMD="dijkstra" \
#   nix run .#job-create-stake-pool-bls-keys
# 
# POOL_NAMES="${ENV}3-bp-c-1" \
#   STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}3" \
#   ERA_CMD="dijkstra" \
#   nix run .#job-create-stake-pool-bls-keys
# 
# # # Bug in rc-2026w49 prevents this from working
# # POOL_NAMES="${ENV}1-bp-a-1" \
# #   STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}1" \
# #   ERA_CMD="dijkstra" \
# #   USE_BLS="true" \
# #   BLS_ONLY="true" \
# #   SUBMIT_TX="false" \
# #   nix run .#job-reregister-stake-pools
# 
# cardano-cli dijkstra stake-pool bls-registration-certificate offline \
#   --registration-certificate-file leios1-bp-a-1-registration.cert \
#   --bls-signing-key-file workbench/custom/groups/leios1/deploy/leios1-bp-a-1-bls.skey \
#   --out-file leios1-bp-a-1-reregistration.cert
# 
# cardano-cli dijkstra stake-pool bls-registration-certificate offline \
#   --registration-certificate-file leios2-bp-b-1-registration.cert \
#   --bls-signing-key-file workbench/custom/groups/leios2/deploy/leios2-bp-b-1-bls.skey \
#   --out-file leios2-bp-b-1-reregistration.cert
# 
# cardano-cli dijkstra stake-pool bls-registration-certificate offline \
#   --registration-certificate-file leios3-bp-c-1-registration.cert \
#   --bls-signing-key-file workbench/custom/groups/leios3/deploy/leios3-bp-c-1-bls.skey \
#   --out-file leios3-bp-c-1-reregistration.cert
# 
# POOL_NAMES=leios1-bp-a-1 \
#   STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}1" \
#   ERA_CMD=dijkstra \
#   POOL_REGISTRATION_CERT=leios1-bp-a-1-reregistration.cert \
#   SUBMIT_TX=true \
#   nix run .#job-reregister-stake-pools
# wait-for-mempool
# 
# POOL_NAMES=leios2-bp-b-1 \
#   STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}2" \
#   ERA_CMD=dijkstra \
#   POOL_REGISTRATION_CERT=leios2-bp-b-1-reregistration.cert \
#   SUBMIT_TX=true \
#   nix run .#job-reregister-stake-pools
# wait-for-mempool
# 
# POOL_NAMES=leios3-bp-c-1 \
#   STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}3" \
#   ERA_CMD=dijkstra \
#   POOL_REGISTRATION_CERT=leios3-bp-c-1-reregistration.cert \
#   SUBMIT_TX=true \
#   nix run .#job-reregister-stake-pools
# wait-for-mempool
# 
# Fill the faucet and centrifuge while still in van Rossem as once in Dijkstra
# Tx construction and submission tools are not yet available, and if Leios
# activates, db-synthesizer will cease to function.
#
# Faucet:
#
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

watch 'cardano-cli query tip; echo; cardano-cli query tx-mempool info'
cardano-cli query utxo --address "$FAUCET_ADDR" | jq length
rm ./*.txsigned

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

watch 'cardano-cli query tip; echo; cardano-cli query tx-mempool info'
cardano-cli query utxo --address "$FAUCET_ADDR" | jq length
rm ./*.txsigned

# Setup the faucet stakepool delegation
NOMENU=true scripts/setup-delegation-accounts.py \
  --testnet-magic "$TESTNET_MAGIC" \
  --signing-key-file "$PAYMENT_KEY.skey" \
  --wallet-mnemonic <(echo "$FAUCET_MNEMONIC") \
  --num-accounts "500" \
  --delegation-amount "$FAUCET_DELEGATION"

cardano-cli query utxo --whole-utxo \
  | jq --argjson faucetDeleg "$FAUCET_DELEGATION" \
    'to_entries | map(select(.value.value.lovelace == $faucetDeleg)) | length'
rm ./*.txsigned

## Centrifuge
##
#CENTRIFUGE_ADDR=$(just sops-decrypt-binary secrets/groups/leios1/deploy/leios1-centrifuge-a-1-fund.addr)
#ln -sf "$(realpath workbench/custom/rundir/node.socket)" /tmp/cardano-node.sock
#export CARDANO_NODE_SOCKET_PATH="/tmp/cardano-node.sock"
#NOMENU=true scripts/playground/fund-centrifuge.nu send-funds \
#  --funding-address-secret "$PAYMENT_KEY.addr" \
#  --funding-signing-key-secret "$PAYMENT_KEY.skey" \
#  --destination-address-secret <(echo "$CENTRIFUGE_ADDR") \
#  --testnet-magic "$TESTNET_MAGIC" \
#  --utxo-count 50000 \
#  --utxo-lovelace 10000000000
#
#cardano-cli query utxo --address "$CENTRIFUGE_ADDR" | jq length
#
# In epoch 2, submit a Dijkstra hard fork:
# For w36 respin, submitted at block:
# ❯ cardano-cli query tip
# {
#     "block": 2220,
#     "epoch": 2,
#     "era": "Conway",
#     "hash": "990d69b28e0391692d737939f5ff229cd0ca1340da1c7c09d18ab144a2deb96d",
#     "slot": 45471,
#     "slotInEpoch": 2271,
#     "slotsToEpochEnd": 19329,
#     "syncProgress": "16.79"
# }
# echo "Submitting a Dijkstra hard fork action..."
# PROPOSAL_ARGS=("--protocol-major-version" "12" "--protocol-minor-version" "0")
# ACTION="create-hardfork" \
#   STAKE_KEY="$GENESIS_DIR/groups/${ENV}1/no-deploy/${ENV}1-bp-a-1-owner-stake" \
#   nix run .#job-submit-gov-action -- "${PROPOSAL_ARGS[@]}"
# wait-for-mempool
# 
# export ACTION_TX_ID=$(
#   cardano-cli latest query gov-state --testnet-magic "$TESTNET_MAGIC" \
#     | jq -r '.proposals | map(select(.proposalProcedure.govAction.tag == "HardForkInitiation")) | .[0].actionId.txId'
# )
# 
# for i in $(seq 1 "$NUM_CC_KEYS"); do
#   echo "Submitting the CC$i vote for the Dijkstra hard fork..."
#   DECISION=yes \
#     ROLE=cc \
#     VOTE_KEY="$CC_DIR/cc-$i-hot" \
#     nix run .#job-submit-vote
#   wait-for-mempool
#   echo
# done
# 
# echo "Submitting the drep-0 vote for the Dijkstra hard fork..."
#   DECISION=yes \
#   ROLE=drep \
#   VOTE_KEY="$DREP_DIR/drep-0" \
#   nix run .#job-submit-vote
# wait-for-mempool
# 
# echo "Submitting the pool 1 vote for the Dijkstra hard fork..."
# DECISION=yes \
#   ROLE=spo \
#   VOTE_KEY="$GENESIS_DIR/groups/${ENV}1/no-deploy/${ENV}1-bp-a-1-cold" \
#   nix run .#job-submit-vote
# wait-for-mempool
# 
# echo "Submitting the pool 2 vote for the Dijkstra hard fork..."
# DECISION=yes \
#   ROLE=spo \
#   VOTE_KEY="$GENESIS_DIR/groups/${ENV}2/no-deploy/${ENV}2-bp-b-1-cold" \
#   nix run .#job-submit-vote
# wait-for-mempool
# 
# echo "Submitting the pool 3 vote for the Dijkstra hard fork..."
# DECISION=yes \
#   ROLE=spo \
#   VOTE_KEY="$GENESIS_DIR/groups/${ENV}3/no-deploy/${ENV}3-bp-c-1-cold" \
#   nix run .#job-submit-vote
# wait-for-mempool
# 
# # Let a few blocks forge and then obtain slotsToEpochEnd from `cardano-cli latest query tip`
# # Start 1m before epoch 3
# echo "Synthesize blocks until just before the Dijkstra hard fork ratifies, epoch 3"
# synth-slots $((18928 - 60))
# run-node-faketime "$(date -u -d "$START_TIME + 18 hours - 1 minute" "+%Y-%m-%dT%H:%M:%SZ")"
# 
# # After the epoch rollover into epoch 3, verify the Dijkstra hard fork has ratified:
# cardano-cli latest query gov-state | jq '.futurePParams.contents.protocolVersion'
# 
# # Example output:
# # {
# #   "major": 12,
# #   "minor": 0
# # }
# 
# # Let a few blocks forge and then obtain slotsToEpochEnd from `cardano-cli latest query tip`
# # Start 1m before epoch 4
# echo "Synthesize blocks until just before the Dijkstra hard fork enacts, epoch 4"
# synth-slots $((21008 - 60))
# run-node-faketime "$(date -u -d "$START_TIME + 24 hours - 1 minute" "+%Y-%m-%dT%H:%M:%SZ")"
# 
# # After the epoch rollover into epoch 4, verify the Dijkstra hard fork has enacted:
# cardano-cli query protocol-parameters | jq .protocolVersion
# 
# # Example output:
# # {
# #   "major": 12,
# #   "minor": 0
# # }
# 
# # Now switch back into leios w36 cardano-cli for dijkstra support
# . scripts/playground/leios-pin.sh
# 
# # Reregister the pools with BLS keys
# # First back up the pool state and ledger state to compare before making modifications
# cardano-cli query pool-state --all-stake-pools > pool-state.json
# cardano-cli query ledger-state > ledger-state.json
# 
# # Then generate BLS keys for the pools
# POOL_NAMES="leios1-bp-a-1" \
#   ERA_CMD=dijkstra \
#   STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}1" \
#   nix run .#job-create-stake-pool-bls-keys
# 
# POOL_NAMES="leios2-bp-b-1" \
#   ERA_CMD=dijkstra \
#   STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}2" \
#   nix run .#job-create-stake-pool-bls-keys
# 
# POOL_NAMES="leios3-bp-c-1" \
#   ERA_CMD=dijkstra \
#   STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}3" \
#   nix run .#job-create-stake-pool-bls-keys
# 
# # # And finally, re-register the pools with the BLS keys
# # POOL_NAMES="leios1-bp-a-1" \
# #   STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}1" \
# #   ERA_CMD=dijkstra \
# #   USE_BLS=true \
# #   SUBMIT_TX=true \
# #   nix run .#job-reregister-stake-pools
# # wait-for-mempool
# # 
# # POOL_NAMES="leios2-bp-b-1" \
# #   STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}2" \
# #   ERA_CMD=dijkstra \
# #   USE_BLS=true \
# #   SUBMIT_TX=true \
# #   nix run .#job-reregister-stake-pools
# # wait-for-mempool
# # 
# # POOL_NAMES="leios3-bp-c-1" \
# #   STAKE_POOL_DIR="$GENESIS_DIR/groups/${ENV}3" \
# #   ERA_CMD=dijkstra \
# #   USE_BLS=true \
# #   SUBMIT_TX=true \
# #   nix run .#job-reregister-stake-pools
# # wait-for-mempool
# 
# # Check for futurePoolParams and that it includes a spsLeiosKey struct
# cardano-cli query pool-state --all-stake-pools
# 
# # Let a few blocks forge and then obtain slotsToEpochEnd from `cardano-cli latest query tip`
# # Start 1m before epoch 5
# echo "Synthesize blocks until just before the BLS keys take effect, epoch 5"
# synth-slots $((20941 - 60))
# run-node-faketime "$(date -u -d "$START_TIME + 30 hours - 1 minute" "+%Y-%m-%dT%H:%M:%SZ")"
# 
# # Check that spsLeiosKey has been incorporated into the pools
# # This should now be "Mark" stake snapshot with BLS keys present
# cardano-cli query pool-state --all-stake-pools
# 
# # Let a few blocks forge and then obtain slotsToEpochEnd from `cardano-cli latest query tip`
# # Start 1m before epoch 6
# echo "Synthesize blocks until just before the BLS keys get the set stake snapshot, epoch 6"
# synth-slots $((13862 - 60))
# run-node-faketime "$(date -u -d "$START_TIME + 36 hours - 1 minute" "+%Y-%m-%dT%H:%M:%SZ")"
# 
# # This should now be "Set" stake snapshot with BLS keys present
# # Let a few blocks forge and then obtain slotsToEpochEnd from `cardano-cli latest query tip`
# # Start 1m before epoch 7
# echo "Synthesize blocks until just before the BLS keys get the go stake snapshot, epoch 7"
# synth-slots $((21529 - 60))
# run-node-faketime "$(date -u -d "$START_TIME + 42 hours - 1 minute" "+%Y-%m-%dT%H:%M:%SZ")"
# 
# # This should now be "Go" stake snapshot with BLS keys present
# # BLS keys should now be active for Leios (as of "Set" snapshot)
# 
# # Note the current point of the chain and log time; take a backup if desired.
# # ❯ cardano-cli query tip
# # {
# #     "block": 7523,
# #     "epoch": 7,
# #     "era": "Dijkstra",
# #     "hash": "172f76470f90cfe7eecde1542492aa5e9e6e4c269a8a282e7995aaf15a2e6ee2",
# #     "slot": 151212,
# #     "slotInEpoch": 12,
# #     "slotsToEpochEnd": 21588,
# #     "syncProgress": "54.97"
# # }
# #
# # 2026-09-08 18:00:22.0015Z
# 
# # Calculate the required slots to reach realtime and project slightly forward,
# # where the first time is the target and the second time is the last log stamp
# # above:
# echo $(( $(date -u -d '2026-09-10 06:00:00Z' +%s) - $(date -u -d '2026-09-08 18:00:22Z' +%s) ))
# 129578
# 
# echo "Synthesize blocks until the just ahead of realtime target"
# synth-slots 129578
# 
# # Give it a start to verify it is working at the target time:
# run-node-faketime "2026-09-10T06:00:00Z"
# 
# # Or, alternatively, continue playing the chain at an accelerated rate (100x in this example)
# # until the chain is a bit ahead of realtime to allow for seamless transfer.
# #
# # The datetime provided in the command is the timepoint your want to start
# # accelerated forging.
# faketime-fast-at "2026-09-08T18:00:22Z" "100"
