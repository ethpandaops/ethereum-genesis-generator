#!/bin/bash

set -e
cd "$(dirname "$0")"

# Fails the test run when a value does not match the expected one
assert_eq() {
    local name=$1 actual=$2 expected=$3
    if [ "$actual" != "$expected" ]; then
        echo "❌ $name: expected '$expected', got '$actual'"
        exit 1
    fi
    echo "✅ $name: $actual"
}

# Creates a fresh, never-used output dir, so a stale genesis.json from a
# previous case (e.g. lagging bind mount sync on Docker Desktop) can't make
# the generator skip EL genesis
fresh_output() {
    local dir
    dir=$(mktemp -d "$PWD/output/$1.XXXXXX")
    chmod 777 "$dir"
    echo "$dir"
}

echo "================================"
echo "Building docker image with tag :master"
echo "================================"
echo ""
docker build -t ethpandaops/ethereum-genesis-generator:master "$PWD/.."

echo "================================"
echo "Running All BPO Tests"
echo "================================"
echo ""

mkdir -p output
eip8282_addrs=$(sed -n 's/^eip8282_.*_address: "\(.*\)"/\1/p' "$PWD/../apps/el-gen/system-contracts.yaml")
assert_eq "EIP-8282 address count" "$(wc -w <<<"$eip8282_addrs" | tr -d ' ')" "2"
eip8483_addrs=$(sed -n 's/^eip8483_.*_address: "\(.*\)"/\1/p' "$PWD/../apps/el-gen/system-contracts.yaml")
assert_eq "EIP-8483 address count" "$(wc -w <<<"$eip8483_addrs" | tr -d ' ')" "3"

echo "=== Test Case 1: Osaka only ==="
echo "Expected: no osaka entry in blobSchedule (cancun and prague only)"
rm -rf output/metadata
docker run -u "$(id -u):$(id -g)" --rm -v $PWD/output:/data -v $PWD/test-cases/case1-osaka-only.env:/config/values.env ethpandaops/ethereum-genesis-generator:master el > /dev/null 2>&1
echo "Result:"
jq -c '.config.blobSchedule' output/metadata/genesis.json
echo ""

echo "=== Test Case 2: Osaka → BPO_1 → Amsterdam ==="
echo "Expected: bpo1: 8/12 (explicit), no amsterdam entry"
rm -rf output/metadata
docker run -u "$(id -u):$(id -g)" --rm -v $PWD/output:/data -v $PWD/test-cases/case2-osaka-bpo-amsterdam.env:/config/values.env ethpandaops/ethereum-genesis-generator:master el > /dev/null 2>&1
echo "Result:"
jq -c '.config.blobSchedule | {bpo1}' output/metadata/genesis.json
echo ""

echo "=== Test Case 3: Osaka → Amsterdam → BPO_1 ==="
echo "Expected: bpo1: 12/18 (explicit), no amsterdam entry"
rm -rf output/metadata
docker run -u "$(id -u):$(id -g)" --rm -v $PWD/output:/data -v $PWD/test-cases/case3-osaka-amsterdam-bpo.env:/config/values.env ethpandaops/ethereum-genesis-generator:master el > /dev/null 2>&1
echo "Result:"
jq -c '.config.blobSchedule | {bpo1}' output/metadata/genesis.json
echo ""

echo "=== Test Case 4: Multiple BPOs ==="
echo "Expected: bpo1: 8/12, bpo2: 9/14, bpo3: 15/24 (all explicit),"
echo "          no osaka/amsterdam entries"
rm -rf output/metadata
docker run -u "$(id -u):$(id -g)" --rm -v $PWD/output:/data -v $PWD/test-cases/case4-multiple-bpos.env:/config/values.env ethpandaops/ethereum-genesis-generator:master el > /dev/null 2>&1
echo "Result:"
jq -c '.config.blobSchedule | {bpo1, bpo2, bpo3}' output/metadata/genesis.json
echo ""

echo "=== Test Case 5: FRAMES_ENABLED (Heze off on CL, bogota active on EL) ==="
echo "Expected: config.yaml HEZE_FORK_EPOCH: 18446744073709551615,"
echo "          genesis.json has bogotaTime=404, EIP-8141 + opted-in EIP-8250/8272/8148/8253 deployed,"
echo "          and EIP-8483 PQ registration contracts absent (CL stays on Gloas)"
rm -rf output/metadata output/parsed
docker run -u "$(id -u):$(id -g)" --rm -v "$PWD/output:/data" -v "$PWD/test-cases/case5-frames-enabled.env:/config/values.env" ethpandaops/ethereum-genesis-generator:master all > /dev/null 2>&1
echo "Result:"
assert_eq "HEZE_FORK_EPOCH" "$(grep '^HEZE_FORK_EPOCH:' output/metadata/config.yaml)" "HEZE_FORK_EPOCH: 18446744073709551615"
assert_eq "bogotaTime" "$(jq -r '.config.bogotaTime' output/metadata/genesis.json)" "404"
assert_eq "EIP-8141 expiry verifier deployed with FRAMES_ENABLED=true" "$(jq -r '.alloc | has("0x81413f0cF12e9b6a49B1D0439E081c577D57FfFf")' output/metadata/genesis.json)" "true"
assert_eq "EIP-8250 nonce manager deployed when opted in" "$(jq -r '.alloc | has("0x8250968C12e01A19d6F667b9B2F3b3A4d0e51cB7")' output/metadata/genesis.json)" "true"
assert_eq "EIP-8272 recent root deployed when opted in" "$(jq -r '.alloc | has("0x8272D9679689Ea2f307140CdF9002D27dC00Ffff")' output/metadata/genesis.json)" "true"
assert_eq "EIP-8148 sweep threshold deployed when opted in" "$(jq -r '.alloc | has("0x00003560fC19181eD4576a690F3e63271f008148")' output/metadata/genesis.json)" "true"
assert_eq "zeroNonceStorageAccounts when opted in" "$(jq -r '.config.zeroNonceStorageAccounts | length' output/metadata/genesis.json)" "28"
for addr in $eip8483_addrs; do
    assert_eq "EIP-8483 $addr absent with FRAMES_ENABLED=true" "$(jq -r --arg a "$addr" '.alloc | has($a)' output/metadata/genesis.json)" "false"
done
out=$(fresh_output case5-bad-bool)
if docker run -u "$(id -u):$(id -g)" --rm -e DEPLOY_EIP8483_CONTRACTS=TRUE -v "$out:/data" -v "$PWD/test-cases/case5-frames-enabled.env:/config/values.env" ethpandaops/ethereum-genesis-generator:master el > /dev/null 2>&1; then
    echo "❌ invalid DEPLOY_EIP8483_CONTRACTS=TRUE with FRAMES_ENABLED=true should have failed"
    rm -rf "$out"
    exit 1
fi
echo "✅ invalid DEPLOY_EIP8483_CONTRACTS=TRUE rejected with FRAMES_ENABLED=true"
rm -rf "$out"
echo ""

echo "=== Test Case 6: GAS_LIMIT_SCHEDULE with a genesis entry (unsorted input) ==="
echo "Expected: epoch 0 entry kept, schedule sorted by epoch"
out=$(fresh_output case6)
docker run -u "$(id -u):$(id -g)" --rm -v $out:/data -v $PWD/test-cases/case6-gas-limit-schedule-genesis.env:/config/values.env ethpandaops/ethereum-genesis-generator:master all > /dev/null 2>&1
echo "Result:"
assert_eq "GAS_LIMIT_SCHEDULE" "$(grep -A4 '^GAS_LIMIT_SCHEDULE:' $out/metadata/config.yaml | tr -s ' \n' ' ')" \
    "GAS_LIMIT_SCHEDULE: - EPOCH: 0 GAS_LIMIT: 60000000 - EPOCH: 4 GAS_LIMIT: 100000000 "
rm -rf "$out"
echo ""

echo "=== Test Case 7: SLOT_DURATION_MS override (mainnet) ==="
echo "Expected: fork times use 6s slots"
out=$(fresh_output case7)
docker run -u "$(id -u):$(id -g)" --rm -v $out:/data -v $PWD/test-cases/case7-slot-duration-override.env:/config/values.env ethpandaops/ethereum-genesis-generator:master all > /dev/null 2>&1
echo "Result:"
assert_eq "SLOT_DURATION_MS" "$(grep '^SLOT_DURATION_MS:' $out/metadata/config.yaml)" "SLOT_DURATION_MS: 6000"
assert_eq "amsterdamTime" "$(jq -r '.config.amsterdamTime' $out/metadata/genesis.json)" "12308"
assert_eq "EIP-8483 contracts skipped when Heze not scheduled" "$(jq -r --arg addrs "$eip8483_addrs" '.alloc as $alloc | any($addrs | split("\n")[] | select(length > 0); . as $a | $alloc | has($a))' $out/metadata/genesis.json)" "false"
rm -rf "$out"
echo ""

echo "=== Test Case 8: Rescoped Heze auto-deploys EIP-8483 (and defaults excluded EIPs to off) ==="
out=$(fresh_output case8)
docker run -u "$(id -u):$(id -g)" --rm -v "$out:/data" -v "$PWD/test-cases/case8-heze-eip8483.env:/config/values.env" ethpandaops/ethereum-genesis-generator:master all > /dev/null 2>&1
assert_eq "HEZE_FORK_EPOCH" "$(grep '^HEZE_FORK_EPOCH:' "$out/metadata/config.yaml")" "HEZE_FORK_EPOCH: 1"
assert_eq "genesis.ssz generated" "$(test -s "$out/metadata/genesis.ssz" && echo true || echo false)" "true"
assert_eq "no EIP8483_FORK_EPOCH in config.yaml" "$(grep -c '^EIP8483_FORK_' "$out/metadata/config.yaml" || true)" "0"
assert_eq "no INCLUSION_LIST_DUE_BPS in config.yaml" "$(grep -c '^INCLUSION_LIST_DUE_BPS:' "$out/metadata/config.yaml" || true)" "0"
assert_eq "no MAX_REQUEST_INCLUSION_LIST in config.yaml" "$(grep -c '^MAX_REQUEST_INCLUSION_LIST:' "$out/metadata/config.yaml" || true)" "0"
assert_eq "amsterdamTime" "$(jq -r '.config.amsterdamTime' "$out/metadata/genesis.json")" "0"
assert_eq "bogotaTime" "$(jq -r '.config.bogotaTime' "$out/metadata/genesis.json")" "212"
for addr in $eip8282_addrs; do
    assert_eq "EIP-8282 $addr deployed on Heze" "$(jq -r --arg a "$addr" '.alloc | has($a)' "$out/metadata/genesis.json")" "true"
done
assert_eq "EIP-8141 expiry verifier auto-deployed on Heze" "$(jq -r '.alloc | has("0x81413f0cF12e9b6a49B1D0439E081c577D57FfFf")' "$out/metadata/genesis.json")" "true"
assert_eq "EIP-8250 nonce manager off by default on Heze" "$(jq -r '.alloc | has("0x8250968C12e01A19d6F667b9B2F3b3A4d0e51cB7")' "$out/metadata/genesis.json")" "false"
assert_eq "EIP-8272 recent root off by default on Heze" "$(jq -r '.alloc | has("0x8272D9679689Ea2f307140CdF9002D27dC00Ffff")' "$out/metadata/genesis.json")" "false"
assert_eq "EIP-8148 sweep threshold off by default on Heze" "$(jq -r '.alloc | has("0x00003560fC19181eD4576a690F3e63271f008148")' "$out/metadata/genesis.json")" "false"
assert_eq "EIP-8253 zeroNonceStorageAccounts off by default on Heze" "$(jq -r '.config | has("zeroNonceStorageAccounts")' "$out/metadata/genesis.json")" "false"
for addr in $eip8483_addrs; do
    assert_eq "EIP-8483 $addr auto-deployed on Heze" "$(jq -r --arg a "$addr" '.alloc | has($a)' "$out/metadata/genesis.json")" "true"
    assert_eq "EIP-8483 $addr has no initial storage" "$(jq -r --arg a "$addr" '.alloc[$a] | has("storage")' "$out/metadata/genesis.json")" "false"
done
rm -rf "$out"

out=$(fresh_output case8-opt-out)
docker run -u "$(id -u):$(id -g)" --rm -e DEPLOY_EIP8483_CONTRACTS=false -v "$out:/data" -v "$PWD/test-cases/case8-heze-eip8483.env:/config/values.env" ethpandaops/ethereum-genesis-generator:master el > /dev/null 2>&1
assert_eq "amsterdamTime on opt-out" "$(jq -r '.config.amsterdamTime' "$out/metadata/genesis.json")" "0"
assert_eq "bogotaTime on opt-out" "$(jq -r '.config.bogotaTime' "$out/metadata/genesis.json")" "212"
assert_eq "EIP-8141 still deployed on EIP-8483 opt-out" "$(jq -r '.alloc | has("0x81413f0cF12e9b6a49B1D0439E081c577D57FfFf")' "$out/metadata/genesis.json")" "true"
for addr in $eip8483_addrs; do
    assert_eq "EIP-8483 $addr skipped when DEPLOY_EIP8483_CONTRACTS=false" "$(jq -r --arg a "$addr" '.alloc | has($a)' "$out/metadata/genesis.json")" "false"
done
rm -rf "$out"

out=$(fresh_output case8-bad-bool)
if docker run -u "$(id -u):$(id -g)" --rm -e DEPLOY_EIP8483_CONTRACTS=TRUE -v "$out:/data" -v "$PWD/test-cases/case8-heze-eip8483.env:/config/values.env" ethpandaops/ethereum-genesis-generator:master el > /dev/null 2>&1; then
    echo "❌ invalid DEPLOY_EIP8483_CONTRACTS=TRUE should have failed"
    rm -rf "$out"
    exit 1
fi
echo "✅ invalid DEPLOY_EIP8483_CONTRACTS=TRUE rejected"
rm -rf "$out"
echo ""

echo "=== Test Case 9: Izar at genesis ==="
echo "Expected: Izar config values, Izar validator records keyed by 40-byte leanXMSS public keys with 40-byte VRF roots"
out=$(fresh_output case9)
docker run -u "$(id -u):$(id -g)" --rm -v "$out:/data" -v "$PWD/test-cases/case9-izar-genesis.env:/config/values.env" ethpandaops/ethereum-genesis-generator:master all > /dev/null 2>&1
echo "Result:"
genesis="$out/parsed/parsedConsensusGenesis.json"
assert_eq "IZAR_FORK_VERSION" "$(grep '^IZAR_FORK_VERSION:' "$out/metadata/config.yaml")" "IZAR_FORK_VERSION: 0xa0000000"
assert_eq "IZAR_FORK_EPOCH" "$(grep '^IZAR_FORK_EPOCH:' "$out/metadata/config.yaml")" "IZAR_FORK_EPOCH: 0"
assert_eq "UNREGISTERED_VALIDATOR_WITHDRAWABILITY_DELAY" "$(grep '^UNREGISTERED_VALIDATOR_WITHDRAWABILITY_DELAY:' "$out/metadata/config.yaml")" "UNREGISTERED_VALIDATOR_WITHDRAWABILITY_DELAY: 16384"
assert_eq "fork versions" "$(jq -r '.fork | "\(.previous_version) \(.current_version)"' "$genesis")" "0x90000000 0xa0000000"
assert_eq "validators" "$(jq -r '.validators | length' "$genesis")" "16"
assert_eq "leanXMSS public key size" "$(jq -r '[.validators[].pubkey | length] | unique | join(",")' "$genesis")" "82"
assert_eq "distinct leanXMSS public keys" "$(jq -r '[.validators[].pubkey] | unique | length' "$genesis")" "16"
assert_eq "VRF root size" "$(jq -r '[.validators[].vrf_root | length] | unique | join(",")' "$genesis")" "82"
assert_eq "izar validator records" "$(jq -r '[.validators[] | has("execution_address") and has("max_effective_balance") and (has("withdrawal_credentials") | not)] | unique | join(",")' "$genesis")" "true"
assert_eq "max effective balance without a sweep threshold" "$(jq -r '[.validators[].max_effective_balance] | unique | join(",")' "$genesis")" "8192000000000"
assert_eq "no sync committee" "$(jq -r 'has("current_sync_committee")' "$genesis")" "false"
assert_eq "EL genesis hash" "$(cat "$out/metadata/deposit_contract_block_hash.txt")" "$(jq -r '.latest_block_hash' "$genesis")"
assert_eq "EL genesis hash is a hash" "$(wc -c < "$out/metadata/deposit_contract_block_hash.txt" | tr -d ' ')" "66"
rm -rf "$out"
echo ""

echo "=== Test Case 10: Heze genesis, Izar at epoch 2, seeded PQ registrations ==="
echo "Expected: a Heze genesis with BLS validators and a slot 0 PQ registration per validator"
out=$(fresh_output case10)
docker run -u "$(id -u):$(id -g)" --rm -e SEED_PQ_REGISTRATIONS=true -v "$out:/data" -v "$PWD/test-cases/case10-heze-pq-registrations.env:/config/values.env" ethpandaops/ethereum-genesis-generator:master all > /dev/null 2>&1
echo "Result:"
genesis="$out/parsed/parsedConsensusGenesis.json"
assert_eq "IZAR_FORK_EPOCH" "$(grep '^IZAR_FORK_EPOCH:' "$out/metadata/config.yaml")" "IZAR_FORK_EPOCH: 2"
assert_eq "genesis fork is heze" "$(jq -r '.fork.current_version' "$genesis")" "0x90000000"
assert_eq "BLS public key size" "$(jq -r '[.validators[].pubkey | length] | unique | join(",")' "$genesis")" "98"
assert_eq "validator registrations" "$(jq -r '.validator_pq_registrations | length' "$genesis")" "16"
assert_eq "each validator registers itself at slot 0" "$(jq -r '[.validator_pq_registrations[] | .target_index == .validator_index and .slot == "0" and .sweep_threshold == "0"] | unique | join(",")' "$genesis")" "true"
assert_eq "pq_data size (leanXMSS public key and VRF root)" "$(jq -r '[.validator_pq_registrations[].pq_data | length] | unique | join(",")' "$genesis")" "162"
assert_eq "distinct leanXMSS public keys" "$(jq -r '[.validator_pq_registrations[].pq_data[0:82]] | unique | length' "$genesis")" "16"
assert_eq "EL genesis hash" "$(cat "$out/metadata/deposit_contract_block_hash.txt")" "$(jq -r '.latest_block_hash' "$genesis")"
rm -rf "$out"

out=$(fresh_output case10-no-seeding)
docker run -u "$(id -u):$(id -g)" --rm -v "$out:/data" -v "$PWD/test-cases/case10-heze-pq-registrations.env:/config/values.env" ethpandaops/ethereum-genesis-generator:master all > /dev/null 2>&1
assert_eq "no registrations without SEED_PQ_REGISTRATIONS" "$(jq -r '.validator_pq_registrations | length' "$out/parsed/parsedConsensusGenesis.json")" "0"
rm -rf "$out"
echo ""

echo "=== Test Case 11: pq fork (consensus-specs pq-orbit) at genesis ==="
echo "Expected: PQ config values, an Izar validator set and the attesting sets of epochs 0 and 1"
out=$(fresh_output case11)
docker run -u "$(id -u):$(id -g)" --rm -v "$out:/data" -v "$PWD/test-cases/case11-pq-orbit-genesis.env:/config/values.env" ethpandaops/ethereum-genesis-generator:master all > /dev/null 2>&1
echo "Result:"
genesis="$out/parsed/parsedConsensusGenesis.json"
assert_eq "PQ_FORK_VERSION" "$(grep '^PQ_FORK_VERSION:' "$out/metadata/config.yaml")" "PQ_FORK_VERSION: 0xef000000"
assert_eq "PQ_FORK_EPOCH" "$(grep '^PQ_FORK_EPOCH:' "$out/metadata/config.yaml")" "PQ_FORK_EPOCH: 0"
assert_eq "CORE_SIZE" "$(grep '^CORE_SIZE:' "$out/metadata/config.yaml")" "CORE_SIZE: 16"
assert_eq "ORBIT_SIZE" "$(grep '^ORBIT_SIZE:' "$out/metadata/config.yaml")" "ORBIT_SIZE: 8"
assert_eq "ATTESTATION_SUBNET_COUNT_PQ" "$(grep '^ATTESTATION_SUBNET_COUNT_PQ:' "$out/metadata/config.yaml")" "ATTESTATION_SUBNET_COUNT_PQ: 1"
assert_eq "SUBNETS_PER_NODE_PQ" "$(grep '^SUBNETS_PER_NODE_PQ:' "$out/metadata/config.yaml")" "SUBNETS_PER_NODE_PQ: 1"
assert_eq "fork versions" "$(jq -r '.fork | "\(.previous_version) \(.current_version)"' "$genesis")" "0xa0000000 0xef000000"
assert_eq "validators" "$(jq -r '.validators | length' "$genesis")" "32"
assert_eq "leanXMSS public key size" "$(jq -r '[.validators[].pubkey | length] | unique | join(",")' "$genesis")" "82"
assert_eq "attesting sets" "$(jq -r '.attesting_sets | length' "$genesis")" "3"
assert_eq "attesting sets of epochs 0 and 1" "$(jq -r '[.attesting_sets[0:2][] | "\(.epoch):\(.core | length)+\(.orbit | length)/\(.orbit_candidate_count)"] | join(" ")' "$genesis")" "0:16+8/16 1:16+8/16"
assert_eq "core entry balance" "$(jq -r '.core_entry_balance' "$genesis")" "0"
assert_eq "EL genesis hash" "$(cat "$out/metadata/deposit_contract_block_hash.txt")" "$(jq -r '.latest_block_hash' "$genesis")"
rm -rf "$out"

out=$(fresh_output case11-no-izar)
if docker run -u "$(id -u):$(id -g)" --rm -e PQ_FORK_EPOCH=0 -v "$out:/data" -v "$PWD/test-cases/case8-heze-eip8483.env:/config/values.env" ethpandaops/ethereum-genesis-generator:master all > /dev/null 2>&1; then
    echo "❌ PQ_FORK_EPOCH without IZAR_FORK_EPOCH should have failed"
    rm -rf "$out"
    exit 1
fi
echo "✅ PQ_FORK_EPOCH without IZAR_FORK_EPOCH rejected"
rm -rf "$out"

out=$(fresh_output case11-no-pq)
docker run -u "$(id -u):$(id -g)" --rm -v "$out:/data" -v "$PWD/test-cases/case9-izar-genesis.env:/config/values.env" ethpandaops/ethereum-genesis-generator:master all > /dev/null 2>&1
assert_eq "PQ_FORK_EPOCH disabled by default" "$(grep '^PQ_FORK_EPOCH:' "$out/metadata/config.yaml")" "PQ_FORK_EPOCH: 18446744073709551615"
assert_eq "CORE_SIZE default" "$(grep '^CORE_SIZE:' "$out/metadata/config.yaml")" "CORE_SIZE: 7168"
assert_eq "ORBIT_SIZE default" "$(grep '^ORBIT_SIZE:' "$out/metadata/config.yaml")" "ORBIT_SIZE: 1024"
assert_eq "izar genesis without pq" "$(jq -r '.fork.current_version' "$out/parsed/parsedConsensusGenesis.json")" "0xa0000000"
rm -rf "$out"
echo ""

echo "================================"
echo "✅ All tests complete!"
echo "================================"
