## Advanced Configuration: Preview Testnet

> **Preview is expected to hard fork to Dijkstra on Monday, 28 December 2026
> at 00:00 UTC.** Operators are encouraged to upgrade to the
> [cardano-node 12.0.1 pre-release](https://github.com/IntersectMBO/cardano-node/releases/tag/12.0.1)
> before then to maintain uninterrupted syncing. Nodes without Dijkstra support
> will stop syncing at the hard fork but can resume once upgraded with the
> corresponding configuration files.
>
> **The hard fork requires the 12.0.1 configuration files, even for nodes
> already running 12.0.0.**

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

- [Node Config](environments-pre/preview/config.json)
- [Tracer Config](environments-pre/preview/tracer-config.json)
- [DB Sync Config](environments-pre/preview/db-sync-config.json)
- [Submit API Config](environments-pre/preview/submit-api-config.json)
- [Node Topology](environments-pre/preview/topology.json)
- [Peer Snapshot](environments-pre/preview/peer-snapshot.json)
- [Checkpoints](environments-pre/preview/checkpoints.json)
- [Byron Genesis](environments-pre/preview/byron-genesis.json)
- [Shelley Genesis](environments-pre/preview/shelley-genesis.json)
- [Alonzo Genesis](environments-pre/preview/alonzo-genesis.json)
- [Conway Genesis](environments-pre/preview/conway-genesis.json)
- [Dijkstra Genesis](environments-pre/preview/dijkstra-genesis.json)
- [Compiled guardrails script](environments-pre/preview/guardrails-script.plutus)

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
