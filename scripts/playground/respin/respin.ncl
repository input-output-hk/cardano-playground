# Respin spec: contracts, amount constructors and derived values.
#
#   let r = import "respin.ncl" in
#   (import "leios-base.ncl") & { ... } | r.Respin
#
# Records are closed and every field is required, except pins.deployed before
# a respin is deployed. Checks sit on the field they
# are about, so an error points at the line that wrote the bad value.
# `nickel test respin.ncl` runs the examples in the docs below.
let check : Bool -> String -> [| 'Ok, 'Error { message : String } |] = fun ok msg => if ok then 'Ok else 'Error { message = msg } in

let Whole = fun what min =>
  std.contract.from_validator (fun n =>
    check (std.is_number n && std.number.is_integer n && n >= min) "expected %{what}, got %{std.to_string n}"
  )
in

# Protocol major versions each era accepts as its genesis protocol version.
let era_pv_major = { conway = [9, 10, 11], dijkstra = [12] } in

let hex = fun bytes => std.string.Matches "^[0-9a-f]{%{std.to_string (bytes * 2)}}$" in

# Eras in hard-fork order, as node-config spells them.
let eras = ["Shelley", "Allegra", "Mary", "Alonzo", "Babbage", "Conway", "Dijkstra"] in
let fork_keys = std.array.map (fun e => "Test%{e}HardForkAtEpoch") eras in

# Genesis and node-config keys a typed field owns; overrides must not set them.
let owned = {
  shelley = [["systemStart"], ["securityParam"], ["activeSlotsCoeff"], ["epochLength"], ["slotLength"], ["networkMagic"], ["maxLovelaceSupply"], ["initialFunds"], ["extraConfig", "initialFunds"], ["protocolParams", "protocolVersion"]],
  alonzo = [["extraConfig", "costModels"]],
  conway = [["govActionDeposit"], ["dRepDeposit"], ["committee"], ["committeeMinSize"], ["committeeMaxTermLength"], ["govActionLifetime"], ["constitution"]],
  dijkstra = [],
  node_config =
    [["LedgerDB", "Snapshots", "SnapshotInterval"]]
    @ (std.array.map (fun e => ["%{e}GenesisHash"]) ["Shelley", "Alonzo", "Conway", "Dijkstra"])
    @ (std.array.map (fun k => [k]) fork_keys),
}
in
let has_path : Array String -> Dyn -> Bool = fun path value =>
  path
  |> std.array.fold_left
    (fun acc key =>
      acc
      |> match {
        'Some r if std.is_record r && std.record.has_field key (r | { _ : Dyn }) => 'Some (r | { _ : Dyn })."%{key}",
        _ => 'None,
      }
    )
    ('Some value) != 'None
in

let unique : Array Dyn -> Bool = fun xs =>
  std.array.length xs == std.array.length (std.array.fold_left (fun acc x => if std.array.elem x acc then acc else acc @ [x]) [] xs)
in

# Governance actions by kind: the fields every action has, then its own. The
# kind decides who votes, so no action lists its voters.
let action_kinds =
  let common = fun tag => {
    kind | std.contract.Equal tag,
    submit_epoch | Whole "an epoch" 0,
    proposal_anchor
      | doc "The action's rationale document."
      | { url | String, hash | hex 32 },
  }
  in
  {
    create-constitution =
      common 'create-constitution
      & {
        constitution
          | {
            anchor_url | String,
            anchor_hash | hex 32,
            script_hash | hex 28 | doc "The guardrails script the new constitution names.",
          },
      },
  }
in

{
  ada
    | doc m%"
      An amount in ADA, as lovelace.

      ```nickel
      ada 10e6 | Amount
      # => 10000000000000
      ```
      "%
    : Number -> [| 'Lovelace Number |]
    = fun n => 'Lovelace (n * 1e6),

  lovelace
    | doc m%"
      An amount in lovelace.

      ```nickel
      lovelace 170000 | Amount
      # => 170000
      ```
      "%
    : Number -> [| 'Lovelace Number |]
    = fun n => 'Lovelace n,

  Amount
    | doc m%"
      A positive whole number of lovelace, written with `ada` or `lovelace`.
      Exports as a plain number. A bare number has no unit and is rejected.

      ```nickel
      10000000 | Amount
      # => error: contract broken by a value
      ```

      ```nickel
      ada 0.0000001 | Amount
      # => error: contract broken by a value
      ```
      "%
    =
      std.contract.custom (fun _label value =>
        value
        |> match {
          'Lovelace n if std.is_number n && std.number.is_integer n && n > 0 => 'Ok n,
          'Lovelace n => 'Error { message = "not a positive whole number of lovelace: %{std.to_string n}" },
          _ => 'Error { message = "write amounts as `ada N` or `lovelace N`, got a bare %{std.to_string (std.typeof value)}" },
        }
      ),

  Rev
    | doc m%"
      A flake ref pinned to a commit, so a respin can be reproduced.

      ```nickel
      "github:o/r/main" | Rev
      # => error: contract broken by a value
      ```
      "%
    = std.string.Matches "^github:[^/]+/[^/]+/[0-9a-f]{40}$",

  Utc = std.string.Matches "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$",

  Hex = hex,

  NotOwning
    | doc m%"
      An override record that leaves the keys owned by typed fields alone.

      ```nickel
      { govActionDeposit = 1 } | NotOwning [["govActionDeposit"]]
      # => error: contract broken by a value
      ```
      "%
    = fun keys =>
      std.contract.from_validator (fun overrides =>
        let hits = std.array.filter (fun p => has_path p overrides) keys in
        check (hits == []) "sets %{std.string.join ", " (std.array.map (std.string.join ".") hits)}, owned by a typed field; set it there"
      ),

  OneOf = fun what options =>
    std.contract.from_validator (fun v =>
      check (std.array.elem v options) "%{std.to_string v} is not a %{what}; one of %{std.string.join ", " (std.array.map std.to_string options)}"
    ),

  SlotCoeff
    | doc "The active slot coefficient f, in (0, 1], such that 10k/f is a whole number of slots."
    = fun k =>
      std.contract.from_validator (fun f =>
        if !(std.is_number f && f > 0 && f <= 1) then
          'Error { message = "must be a number in (0, 1]" }
        else
          let slots = 10 * k / f in
          check (std.number.is_integer slots) "10k/f = %{std.to_string slots} is not a whole number of slots"
      ),

  Pool
    | doc "A backbone pool. It has a BLS vote key exactly when the chain starts in dijkstra: the dijkstra cli requires one, earlier eras have none."
    = {
      name | String,
      group | String,
      pledge | Amount,
      cost | Amount | doc "Fixed pool cost per epoch; at least the genesis minPoolCost.",
      margin | std.contract.from_validator (fun m => check (std.is_number m && m >= 0 && m <= 1) "margin must be in [0, 1], got %{std.to_string m}"),
    },

  UniqueNames = std.contract.from_validator (fun xs => check (unique (std.array.map (fun x => x.name) xs)) "pool names must be unique"),

  GovAction
    | doc m%"
      A governance action, with the fields of its `kind`.

      ```nickel
      { kind = 'create-hardfork, submit_epoch = 0 } | GovAction
      # => error: unknown action kind
      ```
      "%
    =
      std.contract.custom (fun label value =>
        if std.is_record value && std.record.has_field "kind" value && std.is_enum value.kind then
          let k = std.string.from_enum value.kind in
          if std.record.has_field k action_kinds then
            'Ok (std.contract.apply action_kinds."%{k}" label value)
          else
            'Error { message = "unknown action kind '%{k}; one of %{std.string.join ", " (std.record.fields action_kinds)}" }
        else
          'Error { message = "an action is a record with an enum `kind`" }
      ),

  Milestone = {
    epoch | Whole "an epoch" 0,
    check
      | [| 'pools-registered, 'bootstrap-pool-retired, 'cc-hot-keys-authorized, 'drep-registered, 'cost-models-match, 'constitution-enacted, 'bls-keys-in-committee, 'eb-certified |]
      | doc "A postcondition the runner evaluates against the chain.",
    reason | String | doc "Why the developers expect this at this epoch.",
  },

  WholeEpochs
    | doc "A number of days that is a whole number of epochs of the given length in seconds."
    = fun epoch_s =>
      std.contract.from_validator (fun days =>
        let epochs = days * 86400 / epoch_s in
        check (std.is_number days && std.number.is_integer epochs && epochs > 0) "%{std.to_string days} days is %{std.to_string epochs} epochs, not a whole number"
      ),

  InEpochOrder =
    std.contract.from_validator (fun ms =>
      let epochs = std.array.map (fun m => m.epoch) ms in
      check (epochs == std.array.sort std.number.compare epochs) "milestones must be in epoch order"
    ),

  Respin = {
    label | String | doc "Names the journal, archive and book entry; ties the respin to a release.",
    env | String | doc "Selects key dirs, secrets paths and cardano-parts job ENV.",
    network_magic | Whole "a network magic" 1 | doc "--testnet-magic and the genesis protocolMagic.",

    pins
      | doc "Exact revisions of every tool and template the respin uses."
      | {
        node | Rev | doc "Node, cli and db-* tools; one rev so every step uses the same build.",
        template | Rev | doc "iohk-nix flake with cardano-lib/testnet-template: shelley, alonzo, conway specs, node config, topology.",
        dijkstra_genesis
          | doc "The dijkstra genesis, copied as is. Not from the template: a node release can change its fields (rc-2026w49 renamed refInputsCostPerMultiAssetPolicy)."
          | { flake | Rev, path | String },
        deployed
          | doc "The iohk-nix commit that shipped this respin as cardanoLib.environments.<env>, recorded after deployment. The golden test checks its genesis files and node config against the spec. Absent until then."
          | optional
          | { flake | Rev, env | String },
      },

    genesis
      | {
        start_time | Utc | doc "Shelley systemStart; anchors every faketime and synth target.",
        security_param | Whole "k" 1,
        active_slot_coeff
          | doc "f in (0, 1]; 10k/f must be a whole number of slots, the epoch length."
          | SlotCoeff security_param,
        slot_length_ms | Whole "milliseconds" 1,
        start_era | [| 'conway, 'dijkstra |] | doc "Later eras only via governance.actions.",
        protocol_version
          | {
            major | OneOf "%{std.string.from_enum start_era} protocol major" era_pv_major."%{std.string.from_enum start_era}",
            minor | Whole "a minor version" 0,
          },
        genesis_delegate_count | Whole "a count" 1,
        supply
          | doc "Lovelace in genesis. create-testnet-data delegates only part of bootstrap_delegated."
          | { max | Amount, rich_utxo | Amount, bootstrap_delegated | Amount },
        overrides
          | doc "Patches merged into each generated genesis file."
          | {
            shelley | NotOwning owned.shelley,
            alonzo | NotOwning owned.alonzo,
            conway | NotOwning owned.conway,
            dijkstra | NotOwning owned.dijkstra,
          },
      },

    cost_models
      | {
        file | String | doc "Written into alonzo genesis, in effect from epoch 0.",
      },

    node_config_overrides | NotOwning owned.node_config | doc "Patch merged into node-config.json.",

    ipfs_gateway
      | std.string.Matches "^https://"
      | doc "IPFS_GATEWAY_URI for cardano-cli: transaction build fetches ipfs:// governance anchors through it to check their hashes.",

    pool_network
      | {
        relay_host | String,
        relay_port | Whole "a port" 1,
        metadata_base_url | String,
      },

    pools
      | doc "Backbone pools, created and registered by the respin."
      | Array Pool
      | UniqueNames,

    governance
      | {
        cc_count | Whole "a count" 1,
        committee
          | {
            min_size | Whole "a count" 1,
            max_term_epochs | Whole "an epoch count" 1,
            threshold
              | { numerator | Whole "a count" 1, denominator | Whole "a count" 1 }
              | std.contract.from_validator (fun t => check (t.numerator <= t.denominator) "threshold %{std.to_string t.numerator}/%{std.to_string t.denominator} is above 1"),
          },
        action_lifetime_days
          | doc "How long a governance action stays open; must be a whole number of epochs."
          | WholeEpochs derived.epoch_length_s,
        drep_deposit | Amount,
        gov_action_deposit | Amount,
        drep
          | {
            delegate_to_pool | OneOf "pool" (std.array.map (fun p => p.name) pools),
            voting_power | Amount,
          },
        constitution
          | {
            script_url | String,
            script_file
              | String
              | doc "Repo copy of the guardrails script; must hash to script_hash and be what script_url serves.",
            script_hash | Hex 28,
            anchor_url | String,
            anchor_file
              | String
              | doc "Repo copy of the constitution document; must hash to anchor_hash and, for ipfs:// URLs, to the CID.",
            anchor_hash | hex 32,
          },
        actions
          | doc "Governance actions after genesis, submitted by `respin actions`; [] when none. One constitution update at most: a second needs its predecessor's id, which the runner does not look up yet."
          | Array GovAction
          | std.contract.from_validator (fun xs => check (std.array.length (std.array.filter (fun a => a.kind == 'create-constitution) xs) <= 1) "at most one create-constitution action"),
      },

    funding
      | {
        faucet_wallet
          | doc "The faucet service's wallet: faucet and delegation UTxOs go to its address, and the delegation accounts' stake keys derive from its mnemonic. Repo paths, sops encrypted or plain."
          | { address_secret | String, mnemonic_secret | String },
        faucet | { count | Whole "a count" 1, amount | Amount },
        delegation_utxos
          | doc "Paid to the faucet address too, so told apart from faucet UTxOs by amount."
          | { count | Whole "a count" 1, amount | Amount }
          | std.contract.from_validator (fun d => check (d.amount != faucet.amount) "delegation_utxos.amount equals faucet.amount; both go to the faucet address and are counted by amount"),
        delegation_accounts | { count | Whole "a count" 1, amount | Amount },
        centrifuge
          | doc "count 0 leaves the centrifuge unfunded, as rc-2026w49 did."
          | { count | Whole "a count" 0, amount | Amount, address_secret | String },
      },

    milestones
      | doc "Developer intent at epoch boundaries; the runner synthesizes to each epoch and fails when its check does not hold."
      | Array Milestone
      | InEpochOrder,

    derived
      | doc "Computed from the fields above; a spec never sets these."
      = {
        epoch_length_slots = 10 * genesis.security_param / genesis.active_slot_coeff,
        epoch_length_s = epoch_length_slots * genesis.slot_length_ms / 1000,
        snapshot_interval = 40 * genesis.security_param,
        stability_window_slots = 3 * genesis.security_param / genesis.active_slot_coeff,
        gov_action_lifetime_epochs = governance.action_lifetime_days * 86400 / epoch_length_s,
        byron_slot_duration_ms = genesis.slot_length_ms / genesis.active_slot_coeff,
        node_config_forks
          | doc "Every era up to start_era forks at epoch 0; later ones are absent."
          = let upto = { conway = 6, dijkstra = 7 } in
            std.array.slice 0 upto."%{std.string.from_enum genesis.start_era}" fork_keys
            |> std.array.map (fun k => { field = k, value = 0 })
            |> std.record.from_array,
        node_config_compared
          | doc "Node-config keys the spec decides apart from node_config_overrides; compared with the deployment."
          = std.array.map (fun k => [k]) fork_keys @ [["LedgerDB", "Snapshots", "SnapshotInterval"]],
      },
  },
}
