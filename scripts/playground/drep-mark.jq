# Run with jq -n --stream. Keep voting inputs, never the full UTxO or pool snapshots.
def voting_inputs:
  reduce (inputs | select(length == 2)) as [$p, $v] ({};
    if $p == ["lastEpoch"] then .epoch = $v
    elif ($p[4] != "accounts" and $p[4] != "dreps" and $p[4] != "credentials"
          and $p[4] != "proposals" and $p[4] != "numDormantEpochs" and $p[4] != "nextRatifyState") then .
    elif $p[0:2] != ["stateBefore", "esLState"] then .
    elif $p[2:5] == ["delegationState", "vstate", "dreps"] then
      if ($p|length) == 5 then .expiry = $v
      elif $p[6] == "expiry" then .expiry["drep-" + $p[5]] = $v else . end
    elif $p[2:5] == ["delegationState", "vstate", "numDormantEpochs"] then .dormant = $v
    elif $p[2:5] == ["delegationState", "dstate", "accounts"] then
      if $p[6] == "drep" or $p[6] == "balance" or $p[6] == "reward"
      then .accounts[$p[5]][$p[6]] = $v else . end
    elif $p[2:5] == ["utxoState", "stake", "credentials"] then
      if ($p|length) == 5 then .stake = $v else .stake[$p[5]] = $v end
    elif $p[2:5] == ["utxoState", "ppups", "proposals"] then
      if ($p|length) == 5 then .proposals = $v
      elif $p[6] == "expiresAfter" or $p[6] == "actionId" or
           ($p[6] == "proposalProcedure" and ($p[7] == "deposit" or $p[7] == "returnAddr"))
      then setpath(["proposals"] + $p[5:]; $v) else . end
    elif $p[2:6] == ["utxoState", "ppups", "nextRatifyState", "enactedGovActions"] and $p[7] == "actionId"
    then setpath(["enacted", $p[6]] + $p[8:]; $v)
    else . end);

def return_credential:
  if .keyHash then "keyHash-" + .keyHash
  elif .scriptHash then "scriptHash-" + .scriptHash
  else error("Unrecognized proposal return credential") end;

# Like computeDRepDistr, join by staking credential and skip unregistered DReps.
def contributions:
  . as $ledger
  | ((.accounts | to_entries[] | select(.value.drep != null)
      | [.value.drep, (.value.balance // .value.reward), ($ledger.stake[.key] // 0)]),
     (.proposals[].proposalProcedure
      | [$ledger.accounts[.returnAddr.credential | return_credential].drep, .deposit]))
  | select(.[0] == "drep-alwaysAbstain" or .[0] == "drep-alwaysNoConfidence" or
           (.[0] != null and $ledger.expiry[.[0]] != null))
  | if all(.[1:][]; type == "number") then . else error("Missing account balance or proposal deposit") end;

voting_inputs
| if .epoch != $epoch then error("Ledger epoch differs from tip. Rerun the query.")
  elif (.accounts | type) != "object" or (.stake | type) != "object" or (.proposals | type) != "array"
    or (.expiry | type) != "object" or (.dormant | type) != "number"
  then error("Missing DRep inputs in ledger state")
  elif $drep != "" and .expiry[$drep] == null then error("DRep not found in the live ledger")
  elif any(.accounts[]; (has("drep") | not) or (.drep != null and (.drep | type) != "string"))
  then error("Unrecognized DRep delegation format")
  else . end
# With no proposals left to vote on, the next epoch also extends active DRep expiry.
| (.enacted // []) as $enacted
| any(.proposals[]; .expiresAfter > $epoch and (.actionId as $id | $enacted | index($id) == null)) as $voting
| ($epoch + (if $voting then 1 else 0 end) - .dormant) as $cutoff
| .expiry as $expiry
# Keep lovelace amounts separate for exact 64-bit addition in Nushell.
| (reduce contributions as $row ({};
    .[$row[0]][.[$row[0]] | length] = $row[1:])) as $amounts
| {
    active_stake: [$expiry | keys[] | select($expiry[.] >= $cutoff) | $amounts[.][]?[]],
    expired_stake: [$expiry | keys[] | select($expiry[.] < $cutoff) | $amounts[.][]?[]],
    always_abstain: [$amounts["drep-alwaysAbstain"][]?[]],
    always_noconf: [$amounts["drep-alwaysNoConfidence"][]?[]],
    our_stake: [$amounts[$drep][]?[]],
    our_active: ($expiry[$drep] != null and $expiry[$drep] >= $cutoff)
  }
