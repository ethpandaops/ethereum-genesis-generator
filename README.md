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

### Validator balance tiers

By default every genesis validator gets `VALIDATOR_BALANCE`. Setting `VALIDATOR_BALANCE_TIERS` spreads the balances instead.

Variable | Description
-------- | -----------
`VALIDATOR_BALANCE_TIERS` | Genesis balances drawn per tier, `<min>-<max>[:<weight>],...` in ETH, e.g. `1000-2000:1,32-100:2`: validators are taken in mnemonic order in chunks of `VALIDATOR_BALANCE_TIER_CHUNK`, chunks are dealt to the tiers by weight, and each validator gets a random whole multiple of `EFFECTIVE_BALANCE_INCREMENT` in its tier. Balances given in `CL_ADDITIONAL_VALIDATORS` are kept; a tier above the max effective balance of the validator's credentials is refused, so tiers above 32 ETH need `WITHDRAWAL_TYPE=0x02`. Default: empty, `VALIDATOR_BALANCE` for all.
`VALIDATOR_BALANCE_TIER_CHUNK` | Chunk size of `VALIDATOR_BALANCE_TIERS`. Default: empty (25).
`VALIDATOR_BALANCE_SEED` | Seed of the tier balances. Default: empty, derived from `GENESIS_FORK_VERSION`.

### Well-known contracts

Chain-agnostic contracts that live at the same address on (nearly) every EVM chain — such as the deterministic deployment / CREATE2 proxy (`0x4e59…956C`) — are predeployed into genesis automatically. They are inert until called, so downstream tooling (and any CREATE2 address derived from them) works out of the box on a fresh devnet, without relying on a keyless bootstrap transaction.

The set is data-driven from [`apps/el-gen/well-known-contracts.yaml`](apps/el-gen/well-known-contracts.yaml) — add a contract by appending an entry there, no code change needed. Toggle the feature with `PRELOAD_WELL_KNOWN_CONTRACTS` (default `true`). An `ADDITIONAL_PRELOADED_CONTRACTS` entry for the same address still overrides the default.

### Post-quantum genesis (`pq` fork)

Setting `PQ_FORK_EPOCH=0` (with Gloas at genesis and Heze not scheduled) builds the genesis state of the consensus-specs `pq` feature fork: validators and builders are identified by leanXMSS public keys derived from the validator mnemonics with [ERC-8517](https://github.com/ethereum/ERCs/blob/master/ERCS/erc-8517.md) (account seed at `m/5326/3600/<CHAIN_ID>/<role>/<index>`, the secret of an [ERC-8519](https://github.com/ethereum/ERCs/blob/master/ERCS/erc-8519.md) keystore), validators carry a VRF root, and there are no sync committees. The keys depend on `CHAIN_ID`, so a network with another chain ID has other keys for the same mnemonic. Deriving the keys takes a few CPU seconds per validator, so large validator sets should point `XMSS_PUBKEY_URL` at precomputed keys.

Variable | Description
--- | ---
`PQ_FORK_EPOCH` | Set to `0` to start the network on the `pq` fork. Default: disabled.
`PQ_FORK_VERSION` | Fork version of the `pq` fork. Default: `0xe0000000`.
`X_COMMITTEE_COUNTS` | Comma separated committee counts per slot, e.g. `16,8,4,2,1`, written to the CL config as a list. Each entry is held for eight epochs before the next one applies. The genesis state generator refuses a list the validator count cannot support. Default: empty (`[]`), the consensus spec default, which keeps the static committee count.
`XMSS_PUBKEY_URL` | Base URL holding `<mnemonic fingerprint>-<chain id>-<validator\|builder>.bin` files of precomputed leanXMSS public keys and VRF roots (80 bytes per key index). Only the needed range is fetched; missing keys are derived.
`XMSS_PUBKEY_CACHE` | Directory with the same file layout, read before the URL and updated with newly fetched or derived keys.
`XMSS_LEAVES` | Leaves the leanXMSS keys are built over, `first:last` or `full`; needed to derive keys that are not precomputed and checked against precomputed key files.
`VRF_SLOTS` | Slots the VRF keys are built over, `first:last` or `full`; same rules as `XMSS_LEAVES`.
`CL_ADDITIONAL_VALIDATORS` | Keys are derived for mnemonic validators only. Each line of this file must carry its own keys in two extra columns, `<pubkey>:<withdrawal credentials>:[<balance>]:<xmss pubkey>:<vrf root>`; generation fails for a validator without them.
`DEPLOY_EIP7002_CONTRACTS`, `DEPLOY_EIP7251_CONTRACTS`, `DEPLOY_EIP8282_CONTRACTS` | Set to `false` to leave the execution request system contracts out of the execution genesis. Execution clients reject every block when a request contract has no code, so use `stub` to put an inert contract (a single `STOP`) at the address instead: the system call succeeds and no request can ever be emitted.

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
