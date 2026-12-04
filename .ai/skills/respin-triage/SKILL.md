---
name: respin-triage
description: Turn a new ouroboros-leios release into the next leios respin spec. Use when a new rc tag (e.g. rc-2026w50) is out, a leios respin is planned, or someone asks what changed upstream for the respin and what the spec or the respin steps must change.
---

# Respin triage

A respin is a Nickel spec (`scripts/playground/respin/leios-wNN.ncl`, contracts in `respin.ncl`) that nushell steps (`respin.nu`) turn into genesis, keys and a running chain. Triage answers one question for every item of the developers' plan and every upstream change since the previous respin: does the spec, a step, or the contract have to change, and how do we know?

The output is a **ledger**: one row per item, each with a class, its evidence, the action and the verification. A row without evidence is a guess; a guess about timing is a milestone to rehearse.

## Steps

### 1. Brief

The developers' plan for the respin reaches you only through the user, who relays it from Slack. Ask for it in one message, listing what the plan decides and no release file does:

- the ouroboros-leios tag, and when the network starts (`genesis.start_time`)
- the start era and protocol version, and any hard fork after start
- whether pools register with BLS keys at first registration or later
- governance actions after start: constitution, parameter changes, hard forks, with their anchors
- funding: faucet, delegation and centrifuge counts and amounts
- node config or trace levels the developers want
- what they expect to see on chain, and by which epoch (milestones)

Done when the user has answered or marked each point open. The answers are the **brief**: evidence for ledger rows, cited as `brief: <point>`. An open point stays an open question in the hand-over; fill it from neither the previous spec nor the leios testnet config.

### 2. Drift

```nu
nu scripts/playground/respin/respin.nu drift scripts/playground/respin/<previous>.ncl --to <new tag>
```

Pass `--from <tag>` when the previous spec does not pin its dijkstra genesis to ouroboros-leios. Done when the command printed its summary and wrote `workbench/<label>/drift-<tag>.json`. The report holds: both pins and node revs, release notes, added CHANGELOG lines, ouroboros-leios and cardano-node commits, every leaf change in `testnet/config/*.json`, cli and node versions, `--help` diffs of every cli command the steps run, and the db-synthesizer `--help` diff.

### 3. Ledger

Classify every point of the brief and every item of the report: each release-note bullet, CHANGELOG line, testnet config change, cli help diff, synthesizer diff, and each commit whose title touches config, genesis, ledger rules, wire formats, queries or the cli. Follow a linked PR (`gh pr view <url>`) when its title alone does not decide the class. Classes:

- **spec**: a field value changes: a pin, `start_time`, a genesis override, `node_config_overrides`, a milestone epoch.
- **step**: a step must call a tool differently: a renamed or new required flag, a changed output format, a new environment variable, a query the node no longer answers, a credentials format.
- **contract**: the spec needs a field, kind or check `respin.ncl` lacks. Stop and propose the type to the user before editing `respin.ncl`; specs and steps that use it come after agreement.
- **deploy**: matters only to the cluster (colmena, iohk-nix `leios-config.nix`, cardano-parts jobs). Recorded, not acted on.
- **none**: no bearing on the respin, with a one-line reason.

Done when every brief point and every report item has a row: the count of rows equals the count of items, and every non-**none** row names its evidence (brief point, release-note line, PR, commit, or diff hunk). Where the brief and the release disagree (a release note that requires what the plan leaves out), the row says so and becomes a question.

### 4. Draft

Copy the previous spec to `leios-wNN.ncl` and apply the **spec** rows; apply **step** rows to the nushell modules. Every changed spec line gets a comment naming its evidence, as `leios-w49.ncl` does. Then:

```nu
nu scripts/playground/respin/respin.nu plan <new>.ncl --against <previous>.ncl
```

Done when every change `plan` lists maps to a **spec** row, and every **spec** row shows in `plan`.

### 5. Verify

Cheapest first; each command's output goes into the ledger row it verifies.

1. `nu scripts/playground/tests/test-respin-spec.nu` (update its case strings when the spec text they edit moved).
2. `nu scripts/playground/respin/respin.nu check <new>.ncl`
3. `nu scripts/playground/tests/test-respin-rehearsal.nu <new>.ncl --small`, about 6 to 12 minutes.
4. After the deployment, once the spec has `pins.deployed`: `nu scripts/playground/tests/test-respin-genesis.nu <new>.ncl`. This catches edits made between our output and what iohk-nix ships.

Done when every **step** row and every timing claim is exercised by the rehearsal or marked untested in its row.

### 6. Hand over

Give the user the ledger as a table, coded `T1`, `T2`, ... (class, item, evidence, action, verification), then the **contract** proposals and the questions whose answer changes the spec. The new spec and step changes stay uncommitted.

## Where the truth lives

- **Intent**: the brief. Nothing in a repository records it.
- **Capability**: the ouroboros-leios tag. Release notes and `CHANGELOG.md` say what the node does now; `flake.lock`'s `cardano-node-leios` input is the node to pin; `testnet/config/` is the developers' own test network, reference for values the brief leaves to us (genesis parameters, trace names), never for decisions the brief makes. rc-2026w49's testnet config started in Dijkstra with BLS keys; the plan started in Conway without them (`leios-w49-dijkstra.ncl` vs `leios-w49.ncl`).
- **Outputs**: the respin comes first; then the genesis files land in iohk-nix (`leios-respin-wNN`, `cardano-lib/leios/`), cardano-parts locks that as `iohk-nix-ng`, and colmena deploys it. `pins.deployed` records the iohk-nix commit afterwards, and the golden test compares it with the spec.

## Lessons from rc-2026w49

Each cost a rehearsal or a respin hour; check them against every new release.

- **Template lag**: an iohk-nix template's `dijkstra.json` trails node releases. Take the dijkstra genesis from the leios tag (`pins.dijkstra_genesis`) and record deviations as overrides.
- **cli drift**: 11.7 made `transaction txid` print JSON by default, moved `hash` commands to the top level, and made `transaction build` fetch `ipfs://` proposal anchors through `IPFS_GATEWAY_URI` (spec field `ipfs_gateway`). The `cli_help` diffs surface this class.
- **Queries**: `query leios-committee` and `pool-state` need a node-to-client version the w49 node lacks; milestones read `query ledger-state` instead.
- **Synthesizer**: db-synthesizer rejects BLS keys as a fourth credential entry (`bulk.creds.synth.json` carries three), and synthesized blocks drop the mempool, so `advance` refuses to run while txs are pending.
- **Timing**: when BLS keys reach the committee, when an endorser block certifies, when a constitution enacts: these come from ledger rules (e.g. ledger#6310 delays changes to registered pools, not first registrations). Encode each as a milestone and rehearse it; a release note's timing claim is a hypothesis until the rehearsal holds.
- **Load**: an endorser block forms only when the mempool holds more than one ranking block; `eb-certified` needs funding txs beyond that.
