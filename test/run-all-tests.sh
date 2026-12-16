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
assert_eq "EIP-8483 address count" "$(wc -w <<<"$eip8483_addrs" | tr -d ' ')" "2"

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
    assert_eq "EIP-8483 $addr slot 0" "$(jq -r --arg a "$addr" '.alloc[$a].storage["0x0000000000000000000000000000000000000000000000000000000000000000"]' "$out/metadata/genesis.json")" "0xfffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe"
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

echo "=== Test Case 9: pq fork at genesis ==="
echo "Expected: genesis validators are keyed by leanXMSS public keys, inert request contracts in the execution genesis"
out=$(fresh_output case8)
docker run -u 1000:1000 --rm -v $out:/data -v $PWD/test-cases/case9-pq-genesis.env:/config/values.env ethpandaops/ethereum-genesis-generator:master all > /dev/null 2>&1
echo "Result:"
assert_eq "PQ_FORK_EPOCH" "$(grep '^PQ_FORK_EPOCH:' $out/metadata/config.yaml)" "PQ_FORK_EPOCH: 0"
assert_eq "AGGREGATOR_DELAY_BPS" "$(grep '^AGGREGATOR_DELAY_BPS:' $out/metadata/config.yaml)" "AGGREGATOR_DELAY_BPS: 500"
assert_eq "X_COMMITTEE_COUNTS" "$(grep '^X_COMMITTEE_COUNTS:' $out/metadata/config.yaml)" "X_COMMITTEE_COUNTS: []"
assert_eq "AGGREGATE_DUE_BPS_PQ" "$(grep '^AGGREGATE_DUE_BPS_PQ:' $out/metadata/config.yaml)" "AGGREGATE_DUE_BPS_PQ: 6000"
assert_eq "current fork version" "$(jq -r '.fork.current_version' $out/parsed/parsedConsensusGenesis.json)" "0xe0000000"
assert_eq "validators" "$(jq -r '.validators | length' $out/parsed/parsedConsensusGenesis.json)" "4"
assert_eq "first leanXMSS public key" "$(jq -r '.validators[0].pubkey' $out/parsed/parsedConsensusGenesis.json)" "0xe10a9658191c5bde363bc5a6111c281a2728d8a3377a5700597afb6ef158db12fe67bba0a08ad21a"
assert_eq "first VRF root" "$(jq -r '.validators[0].vrf_root' $out/parsed/parsedConsensusGenesis.json)" "0x381a7da3f002a6edd7a6cfffd3d949a5d48676319801d7860d34d707b699ef4b6a6ebcd62b274ee1"
assert_eq "sync committee" "$(jq -r 'has("current_sync_committee")' $out/parsed/parsedConsensusGenesis.json)" "false"
assert_eq "request contract code" "$(jq -r '[.alloc | to_entries[] | select((.key | ascii_downcase) as $a | ["0x00000961ef480eb55e80d19ad83579a64c007002", "0x0000bbddc7ce488642fb579f8b00f3a590007251", "0x0000bff46984e3725691fa540a8c7589300d8282", "0x000064d678505ad48f8ccb093bc65613800e8282"] | index($a)) | .value.code] | unique | join(",")' $out/metadata/genesis.json)" "0x00"
rm -rf "$out"
echo ""
echo "================================"
echo "✅ All tests complete!"
echo "================================"
