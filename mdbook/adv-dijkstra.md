## Advanced Configuration: Dijkstra Testnet

The Dijkstra testnet is an advanced environment for testing Dijkstra features.

Dijkstra testnet forked to dijkstra era on November 1st 2026 at 00:00 UTC,
epoch 14.

There is currently no pre-release version available for the Dijkstra environment.

The latest version available is cardano-node release `11.2.4`.

#### Configuration files

Compatible with cardano-node release [11.2.4](https://github.com/IntersectMBO/cardano-node/releases/tag/11.2.4)

```
NOTE:
* Node config now ships in the enveloped cardano-config format by default.
  Legacy flat configurations remain supported and can be converted with
  `cardano-node config migrate`.  See the 11.2.4 release notes for more detail.

* Avoid connecting PeerSharing enabled nodes to a block producer using
`InitiatorOnlyMode` as the block producer's IP will be leaked.
```

- [Node Config](environments-pre/dijkstra/config.json)
- [Tracer Config](environments-pre/dijkstra/tracer-config.json)
- [DB Sync Config](environments-pre/dijkstra/db-sync-config.json)
- [Submit API Config](environments-pre/dijkstra/submit-api-config.json)
- [Node Topology](environments-pre/dijkstra/topology.json)
- [Peer Snapshot](environments-pre/dijkstra/peer-snapshot.json)
- [Byron Genesis](environments-pre/dijkstra/byron-genesis.json)
- [Shelley Genesis](environments-pre/dijkstra/shelley-genesis.json)
- [Alonzo Genesis](environments-pre/dijkstra/alonzo-genesis.json)
- [Conway Genesis](environments-pre/dijkstra/conway-genesis.json)
- [Dijkstra Genesis](environments-pre/dijkstra/dijkstra-genesis.json)
- [Compiled guardrails script](environments-pre/dijkstra/guardrails-script.plutus)

#### Ouroboros Genesis Mode

Ouroboros genesis mode is now the default consensus mode.  If needed, use of
praos mode and the bootstrap peers found in the above topology file can be
reverted to by setting:

* Node config's `ConsensusMode` option to a value of `PraosMode`

#### Faucet

A faucet is available at [https://faucet.dijkstra.play.dev.cardano.org/basic-faucet](https://faucet.dijkstra.play.dev.cardano.org/basic-faucet)

This faucet can be used to obtain test ADA as well as stake delegation for new
pools on the Dijkstra testnet.

#### Guardrails reference script UTxO

For convenience, the guardrails script has been put on a UTxO so that it can be used as reference script in
Treasury Withdrawal and Protocol Parameter Change proposals.

Guardrails script address:
- `addr_test1wr5dsxsgrclqgfpuan9uuts9wgvzdfjq6mxusddca3gzs4c57v00t`
Guardrails script hash:
- `e8d81a081e3e04243ceccbce2e05721826a640d6cdc835b8ec502857`
Guardrails script UTxO:
- `1796b569b11b581a5eafa8f8af999002182340996dd3a8c10415c5a0125bd66b#0`
