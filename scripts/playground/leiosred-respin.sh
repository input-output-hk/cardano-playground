#!/usr/bin/env bash

# Run this for registering all 10 piranha pools with the same keys as
# originally registered.
#
# NOTE that {owner,reward}-payment-stake.addr files may
# change if RICH_KEY has changed on respin

usage() {
  echo "Usage: $0 [--no-pause]"
  echo "  --no-pause  Submit transactions, rotate KES/opcert and deploy all 10 pools without keypresses."
}

pause_for_review=true
if (( $# )); then
  case "$1" in
    --no-pause)
      pause_for_review=false
      # Never submit a stale signed file after an unattended job fails.
      set -e
      ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
  shift
  if (( $# )); then
    usage >&2
    exit 2
  fi
fi

pause_for_key() {
  if [[ $pause_for_review == true ]]; then
    read -n 1 -srp "Press a char to ${1:-continue}, or hit CTRL-C" || exit 1
    echo
  fi
}

. scripts/bash-fns.sh
. scripts/playground/leios-pin.sh

export CURRENT_KES_PERIOD=0
export DEBUG=true
export ENV=leios
export ERA_CMD=dijkstra
export PAYMENT_KEY=secrets/envs/$ENV/utxo-keys/rich-utxo
export POOL_COST=170000000
export POOL_METADATA_BASE_URL="https://pools.play.dev.cardano.org"
export POOL_PLEDGE=1000000000
export POOL_RELAY_PORT=3001
export SUBMIT_TX=false
export TESTNET_MAGIC=164
export UNSTABLE=false
export USE_BLS=true
export USE_DECRYPTION=true
export USE_ENCRYPTION=true
export USE_SHELL_BINS=true

for i in "leiosred1 a" "leiosred2 b" "leiosred3 c" "leiosred4 d" "leiosred5 e" "leiosred6 f" "leiosred7 g" "leiosred8 h" "leiosred9 i" "leiosred10 j"; do
  group=$(echo "$i" | awk -d' ' '{print $1}')
  region=$(echo "$i" | awk -d' ' '{print $2}')
  machine="$group-bp-$region-1"

  export STAKE_POOL_DIR="secrets/groups/$group"
  export POOL_NAMES="$machine"

  echo "Registering and delegating to pool: $machine"
    POOL_RELAY="$machine.play.dev.cardano.org" \
    nix run .#job-register-stake-pools

  echo
  echo "Review the registration transaction:"
  pause_for_key
  cardano-cli debug transaction view --tx-file "$machine-tx-pool-reg.txsigned"
  echo
  pause_for_key "submit the transaction"
  cardano-cli dijkstra transaction submit --tx-file "$machine-tx-pool-reg.txsigned"
  wait-for-mempool

  nix run .#job-delegate-rewards-stake-key

  echo
  echo "Review the delegation transaction:"
  pause_for_key
  cardano-cli debug transaction view --tx-file "$machine-tx-pool-deleg.txsigned"
  echo
  pause_for_key "submit the transaction"
  cardano-cli dijkstra transaction submit --tx-file "$machine-tx-pool-deleg.txsigned"
  wait-for-mempool

  echo
  echo "Rotating KES/opcert"
  pause_for_key
  nix run .#job-rotate-kes-pools
  pause_for_key

  echo
  echo "Deploying $machine "
  pause_for_key deploy
  just apply "$machine"
  echo
done
