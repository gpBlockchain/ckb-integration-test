set -euo pipefail
umask 077
query_runtime=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/cell-query.XXXXXXXX")
query_miners=()

stop_local_miners() {
    local pid
    for pid in "${query_miners[@]}"; do
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    done
    rm -rf -- "$query_runtime"
}

prepare_query_runtime() {
    cd "$query_runtime"
    curl -fsSL --retry 3 -o bench.tar.gz https://github.com/gpBlockchain/ckb-integration-test/releases/download/v0.0.19/ckb-bench-linux-x86_64.tar.gz
    curl -fsSL --retry 3 -o ssl.deb https://security.ubuntu.com/ubuntu/pool/main/o/openssl/libssl1.1_1.1.1f-1ubuntu2.24_amd64.deb
    sha256sum --check <<'SUMS'
a9f6b65fcfca4c2f2c9247d5305e8879e3bbe513b7782d0c55ddc5a568d826cb  bench.tar.gz
7cf39d70a639017d1dd7c8d36daa2258063608688e449fddf40ffdd46f992a78  ssl.deb
SUMS
    tar -xzf bench.tar.gz ckb-bench
    dpkg-deb -x ssl.deb compat
    if ! command -v wrk >/dev/null; then
        local package filename digest metadata
        for package in wrk libluajit-5.1-2 libluajit-5.1-common; do
            metadata=$(apt-cache --no-all-versions show "$package")
            filename=$(awk '/^Filename:/{print $2}' <<<"$metadata")
            digest=$(awk '/^SHA256:/{print $2}' <<<"$metadata")
            curl -fsSL --retry 3 -o "$package.deb" "https://archive.ubuntu.com/ubuntu/$filename"
            printf '%s  %s.deb\n' "$digest" "$package" | sha256sum -c -
            dpkg-deb -x "$package.deb" compat
        done
    fi
    export PATH="$query_runtime/compat/usr/bin:$PATH"
    export LD_LIBRARY_PATH="$query_runtime/compat/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    ./ckb-bench bench --help >/dev/null
    local wrk_version
    wrk_version=$(wrk --version 2>&1 || true)
    [[ "$wrk_version" == *"wrk "* ]] || { printf '%s\n' "$wrk_version" >&2; return 1; }
    cd "$SCRIPT_DIRECTORY"
}

run_query_case() {
    local tps=$1 concurrency=$2 started prefix
    started=$(date +%s)
    echo "Starting cell-query workload at $tps TPS"
    if ! timeout 1h ./ckb-bench bench --rpc-urls "$query_rpc" --is-smoking-test \
        --n-users 11 --n-inout 1 --tx-interval-ms 1 --bench-time-ms 1000000 \
        --tps "$tps" --concurrent-requests "$concurrency" > "bench-$tps.log" 2>&1; then
        tail -100 "bench-$tps.log" >&2
        return 1
    fi
    prefix="reports/report.$tps.1000000.$started.$(date +%s)"
    mv report.json "$prefix.json"
    mv report.html "$prefix.html"
}

run_local_cases() {
    local query_rpc miner_urls output_dir owner_key
    query_rpc=$(python3 -c 'import yaml; print(yaml.safe_load(open("ansible/vars/bastions.yml"))["ckb_benchmark_url"].split()[0])')
    miner_urls=$(python3 -c 'import yaml; print(",".join(yaml.safe_load(open("ansible/vars/bastions.yml"))["ckb_urls"]))')
    owner_key=$(python3 -c 'import yaml; print(yaml.safe_load(open("ansible/vars/bastions.yml"))["ckb_benchmark_owner_privkey"])')
    export CKB_BENCH_OWNER_PRIVKEY="$owner_key"
    output_dir="$SCRIPT_DIRECTORY/job/benchmark-in-10h/ansible/logs"
    cd "$query_runtime"
    mkdir -p reports data "$output_dir"
    ./ckb-bench miner --rpc-urls "$miner_urls" --mining-interval-ms 18000 > miner.log 2>&1 &
    query_miners+=("$!")
    run_query_case 2000 6
    timeout 1h ./ckb-bench miner --rpc-urls "$query_rpc" --mining-interval-ms 10 \
        --min-tx-size 2 --n-blocks 340 > drain.log 2>&1 &
    query_miners+=("$!")
    run_query_case 1 1
    tar -czf "$output_dir/demo.tar.gz" reports
    cd "$SCRIPT_DIRECTORY"
}
