# ethereum-genesis-generator

Create a ethereum consensus/execution layer testnet genesis and optionally expose it via a web server for testing purposes.

### Examples

Create a new file with your custom configuration in `./config/values.env`. You can use the [defaults.env](defaults/defaults.env) file as a template.

```sh
# Create the output directory
mkdir output

# Overwriting the config files and generating the EL and CL genesis
docker run --rm -it -u $UID -v $PWD/output:/data \
  -v $PWD/config/values.env:/config/values.env \
  ethpandaops/ethereum-genesis-generator:master all

# Just creating the EL genesis
docker run --rm -it -u $UID -v $PWD/output:/data \
  -v $PWD/config/values.env:/config/values.env \
  ethpandaops/ethereum-genesis-generator:master el

# Just creating the CL genesis
docker run --rm -it -u $UID -v $PWD/output:/data \
  -v $PWD/config/values.env:/config/values.env \
  ethpandaops/ethereum-genesis-generator:master cl
```
### Environment variables

Name           | Default | Description
-------------- |-------- | ----
SERVER_ENABLED | false   | Enable a web server that will serve the generated files
SERVER_PORT    | 8000    | Web server port

Besides that, you can also use ENV vars in your configuration files. One way of doing this is via the [values.env](config-example/values.env) configuration file. These will be replaced during runtime.

### Validator withdrawal credential types

The `WITHDRAWAL_TYPE` environment variable controls the withdrawal credential prefix for genesis validators. The `WITHDRAWAL_ADDRESS` must be set for all types except `0x00`.

Type | Name | Description
---- | ---- | -----------
`0x00` | BLS withdrawal | Credentials derived from the validator's BLS withdrawal key. No execution address required. Validators must rotate to `0x01` or higher before withdrawals can be processed.
`0x01` | Execution withdrawal | Credentials pointing to an execution layer address. Enables partial and full withdrawals to the specified address. Effective balance is capped at 32 ETH.
`0x02` | Compounding | Like `0x01` but enables reward compounding. Effective balance can grow up to `MAX_EFFECTIVE_BALANCE_ELECTRA` (2048 ETH). Requires Electra or later.
`0xB0` | Builder | Identifies a builder validator (EIP-7732 ePBS). Same address structure as `0x01`/`0x02`. Builders participate in the decentralized block auction mechanism. Requires EIP-7732 or later.

### Well-known contracts

Chain-agnostic contracts that live at the same address on (nearly) every EVM chain — such as the deterministic deployment / CREATE2 proxy (`0x4e59…956C`) — are predeployed into genesis automatically. They are inert until called, so downstream tooling (and any CREATE2 address derived from them) works out of the box on a fresh devnet, without relying on a keyless bootstrap transaction.

The set is data-driven from [`apps/el-gen/well-known-contracts.yaml`](apps/el-gen/well-known-contracts.yaml) — add a contract by appending an entry there, no code change needed. Toggle the feature with `PRELOAD_WELL_KNOWN_CONTRACTS` (default `true`). An `ADDITIONAL_PRELOADED_CONTRACTS` entry for the same address still overrides the default.

### Post-quantum genesis (`pq` fork, consensus-specs `pq-orbit`)

Setting `PQ_FORK_EPOCH=0` (with Gloas and Heze at genesis too, since `pq` builds on Izar and Izar on Heze) builds the genesis state of the consensus-specs `pq` feature fork as the `pq-orbit` branch has it (commit `9fbec5e4`): validators and builders are identified by leanXMSS public keys, validators carry a VRF root and Izar's record (an execution address and a `max_effective_balance` from the sweep threshold in their withdrawal credentials, 8,192 ETH for an ordinary credential), and there are no sync committees. The `Izar` and `PQ` values below are written to the CL config only when `PQ_FORK_EPOCH` is set. The `PQ` defaults are those of the consensus-specs `pq-orbit` mainnet config; `IZAR_FORK_VERSION` follows this generator's numbering of fork versions.

Variable | Description
--- | ---
`PQ_FORK_EPOCH` | Set to `0` to start the network on the `pq` fork. Default: disabled.
`PQ_FORK_VERSION` | Fork version of the `pq` fork. Default: `0xef000000`.
`IZAR_FORK_VERSION` | Fork version of Izar, the previous fork version of a `pq` genesis state. Default: `0xa0000000` (the spec's mainnet config has `0x09000000`).
`IZAR_FORK_EPOCH` | Izar's activation epoch. Default: empty, `PQ_FORK_EPOCH`.
`SEED_PQ_REGISTRATIONS` | With a Heze genesis and a later `PQ_FORK_EPOCH`, seed a finalized PQ registration for every validator with execution withdrawal credentials (`WITHDRAWAL_TYPE` `0x01` or `0x02`) and every builder, from the same leanXMSS keys and VRF roots a `pq` genesis would hold. The upgrade to `pq` exits every validator and builder without one. A network that starts before Heze still has to register its validators through the EIP-8483 contracts. Default: `false`.
`UNREGISTERED_VALIDATOR_WITHDRAWABILITY_DELAY` | Default: `16384`.
`CORE_SIZE` | Validators in the core of the attesting set. Default: `7168`.
`ORBIT_SIZE` | Validators in the orbit of the attesting set. Default: `1024`.
`ATTESTATION_SUBNET_COUNT_PQ` | Default: `1`.
`SUBNETS_PER_NODE_PQ` | Default: `1`.
`XMSS_LEAVES` | Leaves the leanXMSS keys of the network are built over, `first:last` (both included) or `full`. A key over another range is another key, so this is a network parameter like `CHAIN_ID`. Needed to derive keys that are not precomputed. Default: empty, the ranges of the precomputed key files.
`VRF_SLOTS` | Slots the VRF keys of the validators are built over, `first:last` or `full`, as for `XMSS_LEAVES`. Default: empty.
`XMSS_PUBKEY_URL` | Base URL holding the key files of [`eth2-val-tools pq-keys`](https://github.com/ethpandaops/eth2-val-tools): `<mnemonic fingerprint>-<chain id>-<validator\|builder>.bin`, 80 bytes per key index (the 40-byte leanXMSS public key, then the 40-byte VRF root, zero for builders), and the `.json` file of the same name with the ranges of the keys. Only the needed range is fetched; missing keys are derived.
`XMSS_PUBKEY_CACHE` | Directory with the same file layout, read before the URL and updated with newly fetched or derived keys.
`VALIDATOR_BALANCE_TIERS` | Genesis balances drawn per tier, `<min>-<max>[:<weight>],...` in ETH, e.g. `1000-2000:1,32-100:2`: validators are taken in mnemonic order in chunks of `VALIDATOR_BALANCE_TIER_CHUNK` (default 25), chunks are dealt to the tiers by weight, and each validator gets a random whole multiple of `EFFECTIVE_BALANCE_INCREMENT` in its tier. Balances given in `CL_ADDITIONAL_VALIDATORS` are kept; a tier above the max effective balance of the validator's credentials is refused. Default: empty, `VALIDATOR_BALANCE` for all.
`VALIDATOR_BALANCE_TIER_CHUNK` | Chunk size of `VALIDATOR_BALANCE_TIERS`. Default: empty (25).
`VALIDATOR_BALANCE_SEED` | Seed of the tier balances. Default: empty, derived from `GENESIS_FORK_VERSION`.
`CL_ADDITIONAL_VALIDATORS` | Keys are derived for mnemonic validators only. Each line of this file must carry its own keys in two extra columns, `<pubkey>:<withdrawal credentials>:[<balance>]:<xmss pubkey>:<vrf root>`; generation fails for a validator without them.

Keys of mnemonic validators and builders are derived with [ERC-8517](https://github.com/ethereum/ERCs/blob/master/ERCS/erc-8517.md) (account seed at `m/5326/3600/<CHAIN_ID>/<role>/<index>`, the secret of an [ERC-8519](https://github.com/ethereum/ERCs/blob/master/ERCS/erc-8519.md) keystore) as leanVM `0.24.0-beta.1` keys, so they depend on `CHAIN_ID`, `XMSS_LEAVES` and `VRF_SLOTS`. Deriving them is slow for large ranges and validator sets: precompute them with `eth2-val-tools pq-keys` and point `XMSS_PUBKEY_URL` or `XMSS_PUBKEY_CACHE` at the output.

### Shadow Fork
If shadow fork from file is the preferred option, then please ensure the latest block `json` response is collected along with
transactions. This can be done with the below call for example:
```sh
curl -H "Content-Type: application/json" --data-raw '{ "jsonrpc":"2.0","method":"eth_getBlockByNumber", "params":[ "latest", true ], "id":1 }' localhost:8545
```

### Release line explanation
v1 -> bellatrix genesis state
v2 -> capella genesis state
v3 -> deneb genesis state
v4 -> electra genesis state
v5 -> fulu genesis state
v6 -> gloas genesis state
verkle-gen -> verkle genesis state

### Available tools within the image

Name | Source
---- | ----
eth-beacon-genesis | https://github.com/ethpandaops/eth-beacon-genesis
eth2-val-tools | https://github.com/protolambda/eth2-val-tools
el-gen | [apps/el-gen](apps/el-gen)
