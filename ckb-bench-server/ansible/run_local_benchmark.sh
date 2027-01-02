#!/usr/bin/env bash
set -euo pipefail
umask 077
output_dir=$1
mkdir -p "$output_dir" data reports
miner_pid=
stop_miner() {
    if [[ -n "$miner_pid" ]]; then
        kill "$miner_pid" 2>/dev/null || true
        wait "$miner_pid" 2>/dev/null || true
        miner_pid=
    fi
}
trap stop_miner EXIT
trap 'exit 143' TERM
trap 'exit 130' INT

cells_per_user=200
capacity_per_cell=7100000000
premine_blocks=$((USERS * cells_per_user * capacity_per_cell * 1800 / 11917808219178080 + 100))
./ckb-bench miner --rpc-urls "${PREPARE_URLS%%,*}" --mining-interval-ms "$MINING_INTERVAL" > miner.log 2>&1 &
miner_pid=$!
./ckb-bench miner --rpc-urls "${PREPARE_URLS%%,*}" --n-blocks "$premine_blocks" --mining-interval-ms 0
./ckb-bench dispatch --rpc-urls "$PREPARE_URLS" --data-dir ./data --n-users "$USERS" \
    --cells-per-user "$cells_per_user" --capacity-per-cell "$capacity_per_cell"
stop_miner

for inout in 1 2 5 10; do
    started=$(date +%s)
    timeout 1h ./ckb-bench bench --rpc-urls "$RPC_URL" --n-users "$USERS" --n-inout "$inout" \
        --tx-interval-ms "$TX_INTERVAL" --bench-time-ms "$DURATION" --tps "$TPS" \
        --concurrent-requests "$CONCURRENCY" >>bench.log 2>&1 || { tail -40 bench.log >&2; exit 1; }
    prefix="reports/report.$TPS.$DURATION.$inout.$started.$(date +%s)"
    mv report.html "$prefix.html"
    mv report.json "$prefix.json"
done
tar -czf demo.tar.gz reports
mv demo.tar.gz "$output_dir/demo.tar.gz"
