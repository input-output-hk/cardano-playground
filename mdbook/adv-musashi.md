## Advanced Configuration: Musashi Testnet

The Musashi Testnet (MusashiNet) is a prototype environment for evaluating
the Ouroboros Leios protocol extension.  It is an advanced environment intended
for testing and not for production use.

The latest version available is the `ouroboros-leios` release candidate build
[`rc-2026w51a`](https://github.com/input-output-hk/ouroboros-leios/releases/tag/rc-2026w51a).

Network magic: `164`

#### Configuration files

Compatible with the `ouroboros-leios` release candidate build [`rc-2026w51a`](https://github.com/input-output-hk/ouroboros-leios/releases/tag/rc-2026w51a)

MusashiNet started a new chain on 18 December 2026.  If you ran a node on
the previous chain, use the files below and start with a fresh database.

```
NOTE:
* Legacy tracing system is no longer available.

* Avoid connecting PeerSharing enabled nodes to a block producer using
`InitiatorOnlyMode` as the block producer's IP will be leaked.
```

- [Node Config](environments-pre/leios/config.json)
- [Tracer Config](environments-pre/leios/tracer-config.json)
- [DB Sync Config](environments-pre/leios/db-sync-config.json)
- [Submit API Config](environments-pre/leios/submit-api-config.json)
- [Node Topology](environments-pre/leios/topology.json)
- [Peer Snapshot](environments-pre/leios/peer-snapshot.json)
- [Byron Genesis](environments-pre/leios/byron-genesis.json)
- [Shelley Genesis](environments-pre/leios/shelley-genesis.json)
- [Alonzo Genesis](environments-pre/leios/alonzo-genesis.json)
- [Conway Genesis](environments-pre/leios/conway-genesis.json)
- [Dijkstra Genesis](environments-pre/leios/dijkstra-genesis.json)
- [Compiled guardrails script](environments-pre/leios/guardrails-script.plutus)

#### Consensus Mode

The supplied node configuration sets `ConsensusMode` to `GenesisMode`.
Keep `peer-snapshot.json` alongside `topology.json` so the node can load
the peer snapshot.

#### Additional Information

- [Musashi Network](https://www.musashi.network/)
- [Ouroboros Leios — Cardano Scaling](https://leios.cardano-scaling.org/)
- [MusashiNet testnet — getting started](https://leios.cardano-scaling.org/docs/testnet/getting-started/)
