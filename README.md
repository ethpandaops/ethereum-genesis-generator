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

### Heze and Bogota

Heze and Bogota are separate forks. Both are disabled by default, and Bogota must not come before Heze.

Variable | CL config | EL genesis | System contracts
-------- | --------- | ---------- | ----------------
`HEZE_FORK_EPOCH` | `HEZE_FORK_EPOCH` | `hezeTime` | EIP-8483
`BOGOTA_FORK_EPOCH` | none, Bogota is an execution layer fork | `bogotaTime` | EIP-8141, and EIP-8250, EIP-8272, EIP-8148 and EIP-8253 if enabled

An execution client that only knows `bogotaTime` ignores `hezeTime`. For such a client, set both variables to the same epoch.

### Attester slashings (EIP-8560)

`ATTESTER_SLASHINGS_DISABLED_EPOCH` is the first epoch in which a block with attester slashings is invalid. Its default is the value of the preset: `501248` for mainnet, never for minimal. Izar allows attester slashings again, so the value has no effect from `IZAR_FORK_EPOCH` on.

### Validator balance tiers

By default every genesis validator gets `VALIDATOR_BALANCE`. Setting `VALIDATOR_BALANCE_TIERS` spreads the balances instead.

Variable | Description
-------- | -----------
`VALIDATOR_BALANCE_TIERS` | Genesis balances drawn per tier, `<min>-<max>[:<weight>],...` in ETH, e.g. `1000-2000:1,32-100:2`: validators are taken in mnemonic order in chunks of `VALIDATOR_BALANCE_TIER_CHUNK`, chunks are dealt to the tiers by weight, and each validator gets a random whole multiple of `EFFECTIVE_BALANCE_INCREMENT` in its tier. Balances given in `CL_ADDITIONAL_VALIDATORS` are kept; a tier above the max effective balance of the validator's credentials is refused, so tiers above 32 ETH need `WITHDRAWAL_TYPE=0x02`. Default: empty, `VALIDATOR_BALANCE` for all.
`VALIDATOR_BALANCE_TIER_CHUNK` | Chunk size of `VALIDATOR_BALANCE_TIERS`. Default: empty (25).
`VALIDATOR_BALANCE_SEED` | Seed of the tier balances. Default: empty, derived from `GENESIS_FORK_VERSION`.

### Izar genesis and post-quantum keys

Setting `IZAR_FORK_EPOCH=0` (with Gloas and Heze at genesis too) starts the network on Izar (consensus-specs v1.7.3). Izar replaces BLS signatures with leanXMSS, so the genesis validators and builders are identified by leanXMSS public keys and each validator has a VRF root. The keys of mnemonic validators are derived with [ERC-8517](https://github.com/ethereum/ERCs/blob/master/ERCS/erc-8517.md) as [leanVM](https://github.com/leanEthereum/leanVM) `0.25.0` keys, for `CHAIN_ID`. Validators attest in a core and a rotating orbit instead of all at once (EIP-8558), and the genesis state holds these attesting sets for the first two epochs. See the [eth-beacon-genesis README](https://github.com/ethpandaops/eth-beacon-genesis#izar-genesis) for the details of the state.

Variable | Description
--- | ---
`IZAR_FORK_EPOCH` | Izar activation epoch. Default: disabled.
`IZAR_FORK_VERSION` | Fork version of Izar. Default: `0xa0000000`.
`CORE_SIZE` | Validators in the core of the attesting set, the largest effective balances first. Default: `7168`.
`ORBIT_SIZE` | Validators in the orbit of the attesting set, drawn from the others each epoch. Default: `1024`.
`XMSS_LEAVES` | Leaves the leanXMSS keys of the network are built over, `first:last` (both included) or `full`. A key over another range is another key, so this is a network parameter like `CHAIN_ID`. Needed to derive keys that are not precomputed. Default: empty.
`VRF_SLOTS` | Slots the VRF keys of the validators are built over, `first:last` or `full`, as for `XMSS_LEAVES`. Default: empty.
`XMSS_PUBKEY_URL` | Base URL of key files precomputed with [`eth2-val-tools pq-keys`](https://github.com/ethpandaops/eth2-val-tools): `<mnemonic fingerprint>-<chain id>-<validator\|builder>.bin`, 80 bytes per key index. Keys found there are not derived. Default: empty.
`XMSS_PUBKEY_CACHE` | Directory with the same file layout, read before the URL and updated with fetched and derived keys. Default: empty.
`SEED_PQ_REGISTRATIONS` | With a Heze genesis and a later `IZAR_FORK_EPOCH`: write a PQ registration into the genesis state for every validator with `WITHDRAWAL_TYPE` `0x01` or `0x02` and every builder, as the EIP-8483 contracts would. Without a registration the upgrade to Izar exits them. Default: `false`.
`CL_ADDITIONAL_VALIDATORS` | Keys are derived for mnemonic validators only. Each line of this file carries its own in two extra columns, `<pubkey>:<withdrawal credentials>:[<balance>]:<xmss pubkey>:<vrf root>`.

Notes for an Izar genesis:

- Izar creates no validators with BLS withdrawal credentials. With the default `WITHDRAWAL_TYPE=0x00` the validators get no execution address and their balance cannot be withdrawn, so set `0x01` or `0x02`.
- A validator's maximum effective balance is its sweep threshold (EIP-8148), 8,192 ETH unless bytes 1 and 2 of the withdrawal credentials name another: `WITHDRAWAL_TYPE=0x012000` asks for 32 ETH.
- The attesting set of an epoch needs at least `SLOTS_PER_EPOCH` validators, and `CORE_SIZE + ORBIT_SIZE` must not exceed 16,384.
- Deriving keys is slow for large ranges. Precompute them and use `XMSS_PUBKEY_URL` or `XMSS_PUBKEY_CACHE` for more than a few validators.
- The execution layer genesis has no Izar fork: only the consensus config and state change.

### Well-known contracts

Chain-agnostic contracts that live at the same address on (nearly) every EVM chain — such as the deterministic deployment / CREATE2 proxy (`0x4e59…956C`) — are predeployed into genesis automatically. They are inert until called, so downstream tooling (and any CREATE2 address derived from them) works out of the box on a fresh devnet, without relying on a keyless bootstrap transaction.

The set is data-driven from [`apps/el-gen/well-known-contracts.yaml`](apps/el-gen/well-known-contracts.yaml) — add a contract by appending an entry there, no code change needed. Toggle the feature with `PRELOAD_WELL_KNOWN_CONTRACTS` (default `true`). An `ADDITIONAL_PRELOADED_CONTRACTS` entry for the same address still overrides the default.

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
