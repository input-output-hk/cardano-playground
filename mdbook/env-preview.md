## Environment: Preview Testnet

> **Preview is expected to hard fork to Dijkstra on Monday, 28 December 2026
> at 00:00 UTC.** Operators are encouraged to upgrade to the
> [cardano-node 12.0.1 pre-release](https://github.com/IntersectMBO/cardano-node/releases/tag/12.0.1)
> before then to maintain uninterrupted syncing. Nodes without Dijkstra support
> will stop syncing at the hard fork but can resume once upgraded with the
> corresponding configuration files.
>
> **The hard fork requires the 12.0.1 configuration files, even for nodes
> already running 12.0.0.**

Usage: Testing release candidates and mainnet releases. Leads mainnet hard forks by at least 4 weeks.

Ideally stays long running. Only if an issue is found after it forks that's breaking should it be respun.

Epoch length of 1 day. Development flags allowed in configuration files.

Upgrade Strategy:

- Release Candidates - 1/3 of nodes
- Official Releases - 2/3 of nodes
- Hard forks - all nodes
- Community requested to only deploy release candidates and official releases

Changes Requested by: Release Squad Lead

Approvals Required: SRE Tribe Lead, Cardano Head of Engineering, Cardano Head of Architecture

Responsible: IOG SRE

Accountable: Head of SRE/Release Squad Lead

Consulted: SPOs

Informed: Cardano Core Tribe, COO, Director of Engineering

#### Configuration files

Compatible with cardano-node pre-release [12.0.1](https://github.com/IntersectMBO/cardano-node/releases/tag/12.0.1)

```
NOTE:
* cardano-node 12.0.1 requires a Dijkstra genesis file in both flat and
  enveloped configurations.

* Node config now ships in the enveloped cardano-config format by default.
  Legacy flat configurations remain supported and can be converted with
  `cardano-node config migrate`.  See the 11.2.4 release notes for more detail.

* Avoid connecting PeerSharing enabled nodes to a block producer using
`InitiatorOnlyMode` as the block producer's IP will be leaked.
```

- [Node Config](environments/preview/config.json)
- [Tracer Config](environments/preview/tracer-config.json)
- [DB Sync Config](environments/preview/db-sync-config.json)
- [Submit API Config](environments/preview/submit-api-config.json)
- [Node Topology](environments/preview/topology.json)
- [Peer Snapshot](environments/preview/peer-snapshot.json)
- [Checkpoints](environments/preview/checkpoints.json)
- [Byron Genesis](environments/preview/byron-genesis.json)
- [Shelley Genesis](environments/preview/shelley-genesis.json)
- [Alonzo Genesis](environments/preview/alonzo-genesis.json)
- [Conway Genesis](environments/preview/conway-genesis.json)
- [Dijkstra Genesis](environments/preview/dijkstra-genesis.json)
- [Compiled guardrails script](environments/preview/guardrails-script.plutus)

#### Ouroboros Genesis Mode

Ouroboros genesis mode is now the default consensus mode on preview and preprod
testnets starting with node `10.5.0`.  If needed, use of praos mode and the
bootstrap peers found in the above topology file can be reverted to by setting:

* Node config's `ConsensusMode` option to a value of `PraosMode`

#### Guardrails reference script UTxO

For convenience, the guardrails script has been put on a UTxO so that it can be used as reference script in
Treasury Withdrawal and Protocol Parameter Change proposals.

Guardrails script address:
- `addr_test1wrnz82rfr4xml7ql43kpcgcaqjp0rus2ne40ungzrvgyjacg0klve`
Guardrails script hash:
- `e623a8691d4dbff81fac6c1c231d0482f1f20a9e6afe4d021b104977`
Guardrails script UTxO:
- `92f097ee734c771bfd8b97a6b31f37330c02e05bb0a67692118b41ef0248c9d3#0`
