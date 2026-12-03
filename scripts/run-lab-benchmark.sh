#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER_HOST="${1:-}"
SESSION_DIR="${2:-}"
BUS_COUNTS="${BUS_COUNTS:-10 50 100}"
RUNS="${RUNS:-3}"
IMAGE_COUNT="${IMAGE_COUNT:-100}"
FREQUENCY_MS="${FREQUENCY_MS:-0}"
CRITICAL_PERCENTAGE="${CRITICAL_PERCENTAGE:-50}"
RISK_PERCENTAGE="${RISK_PERCENTAGE:-10}"
STARTUP_TIMEOUT_SECONDS="${STARTUP_TIMEOUT_SECONDS:-90}"
WORKER_STARTUP_TIMEOUT_SECONDS="${WORKER_STARTUP_TIMEOUT_SECONDS:-600}"
CLIENT_COMPLETION_TIMEOUT_SECONDS="${CLIENT_COMPLETION_TIMEOUT_SECONDS:-$((IMAGE_COUNT * (FREQUENCY_MS + 50) / 1000 + 300))}"
CLIENT_CALLBACK_BASE_PORT="${CLIENT_CALLBACK_BASE_PORT:-41000}"
CALLBACK_PORTS_PER_HOST="${CALLBACK_PORTS_PER_HOST:-32}"

fail() {
    echo "Error: $*" >&2
    exit 2
}

[[ "$SERVER_HOST" =~ ^[A-Za-z0-9._-]+$ ]] \
    || fail "Usage: $0 <server-host-ip> <shared-session-dir> (set benchmark options with environment variables)"
[[ "$SESSION_DIR" == /* ]] \
    || fail "SESSION_DIR must be an absolute path available at the same path on the server and all six clients."
[[ "$RUNS" =~ ^[1-9][0-9]*$ && "$IMAGE_COUNT" =~ ^[1-9][0-9]*$ ]] \
    || fail "RUNS and IMAGE_COUNT must be positive integers."
[[ "$FREQUENCY_MS" =~ ^[0-9]+$ && "$STARTUP_TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ \
    && "$WORKER_STARTUP_TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ \
    && "$CLIENT_COMPLETION_TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ ]] \
    || fail "Frequency must be non-negative and timeouts positive integers."
[[ "$CRITICAL_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ \
    && "$RISK_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ ]] \
    || fail "Critical and risk percentages must be between 0 and 100."
(( CRITICAL_PERCENTAGE + RISK_PERCENTAGE <= 100 )) \
    || fail "Critical and risk percentages must total at most 100."
[[ "$CLIENT_CALLBACK_BASE_PORT" =~ ^[0-9]+$ \
    && "$CALLBACK_PORTS_PER_HOST" =~ ^[1-9][0-9]*$ ]] \
    || fail "Callback ports must be numeric."
(( CLIENT_CALLBACK_BASE_PORT >= 1
    && CLIENT_CALLBACK_BASE_PORT + 6 * CALLBACK_PORTS_PER_HOST - 1 <= 65535 )) \
    || fail "Callback port range is invalid or exceeds 65535."
read -r -a bus_count_values <<< "$BUS_COUNTS"
(( ${#bus_count_values[@]} > 0 )) || fail "BUS_COUNTS must not be empty."
for bus_count in "${bus_count_values[@]}"; do
    [[ "$bus_count" =~ ^[1-9][0-9]*$ ]] || fail "Invalid bus count: $bus_count"
done

python3 - "$SERVER_HOST" <<'PY' || fail "Broker/server are not reachable at the supplied server IP."
import socket
import sys

host = sys.argv[1]
for port in (10000, 8000):
    with socket.create_connection((host, port), timeout=3):
        pass
PY

mkdir -p "$SESSION_DIR"
SESSION_DIR="$(cd "$SESSION_DIR" && pwd)"
[[ ! -e "$SESSION_DIR/benchmark.conf" ]] \
    || fail "This session already has benchmark.conf; choose a fresh SESSION_DIR to preserve previous results."
mkdir -p "$SESSION_DIR/workers" "$SESSION_DIR/runs" "$SESSION_DIR/raw" "$SESSION_DIR/logs" "$SESSION_DIR/metadata"

cat > "$SESSION_DIR/benchmark.conf.tmp" <<EOF
BUS_COUNTS=$BUS_COUNTS
RUNS=$RUNS
IMAGE_COUNT=$IMAGE_COUNT
FREQUENCY_MS=$FREQUENCY_MS
CRITICAL_PERCENTAGE=$CRITICAL_PERCENTAGE
RISK_PERCENTAGE=$RISK_PERCENTAGE
STARTUP_TIMEOUT_SECONDS=$STARTUP_TIMEOUT_SECONDS
CLIENT_COMPLETION_TIMEOUT_SECONDS=$CLIENT_COMPLETION_TIMEOUT_SECONDS
CLIENT_CALLBACK_BASE_PORT=$CLIENT_CALLBACK_BASE_PORT
CALLBACK_PORTS_PER_HOST=$CALLBACK_PORTS_PER_HOST
EOF
mv "$SESSION_DIR/benchmark.conf.tmp" "$SESSION_DIR/benchmark.conf"

raw_output="$SESSION_DIR/raw.csv"
summary_output="$SESSION_DIR/summary.csv"
allocation_output="$SESSION_DIR/allocation.csv"
printf 'bus_count,run,bus_id,sequence,message_id,tag,latency_ms,jitter_ms,success,archive_success,notification_expected,notification_delivered,notification_success,throughput_msg_per_sec,success_rate,archive_success_rate\n' \
    > "$raw_output"
printf 'bus_count,run,dispatched,archived,archive_success_rate,notifications_expected,notifications_delivered,notification_success_rate,notification_message_success_rate,general_interest_expected,general_interest_delivered,general_interest_delivery_rate,duration_seconds,throughput_msg_per_sec,mean_ack_latency_ms,p95_ack_latency_ms,latency_stddev_ms,mean_jitter_ms,p95_jitter_ms,jitter_stddev_ms,critical_count,critical_mean_ack_latency_ms,critical_p95_ack_latency_ms,critical_latency_stddev_ms,risk_count,risk_mean_ack_latency_ms,risk_p95_ack_latency_ms,risk_latency_stddev_ms\n' \
    > "$summary_output"
printf 'bus_count,run,group,bus_id,client_host,client_hostname,logical_cpu_count\n' \
    > "$allocation_output"

{
    echo "server_ip=$SERVER_HOST"
    echo "captured_at=$(date --iso-8601=seconds 2>/dev/null || date)"
    echo "hostname=$(hostname -f 2>/dev/null || hostname)"
    echo "logical_cpu_count=$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc)"
    lscpu 2>/dev/null | grep -E '^(Model name|CPU\(s\)|Thread|Core|Socket|NUMA node|Architecture):' || true
    free -b 2>/dev/null | awk '/^Mem:/ { print "memory_bytes="$2 }'
    echo "java_version:"
    java -version 2>&1
    echo "os=$(uname -a)"
} > "$SESSION_DIR/metadata/server-host.txt"

abort_on_exit() {
    local status=$?
    if (( status != 0 )); then
        touch "$SESSION_DIR/abort"
        echo "Benchmark aborted. Shared state and logs are retained at $SESSION_DIR" >&2
    fi
}
trap abort_on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

echo "Waiting for all six benchmark workers. Start one worker command on each client computer:"
echo "  SESSION_DIR='$SESSION_DIR' bash scripts/run-distributed.sh benchmark-clients <group> <client-ip> $SERVER_HOST"
for group in 1 2 3 4 5 6; do
    marker="$SESSION_DIR/workers/group-${group}.ready"
    ticks=0
    while [[ ! -f "$marker" ]]; do
        [[ ! -f "$SESSION_DIR/abort" ]] || fail "A worker aborted before benchmark start."
        (( ticks < WORKER_STARTUP_TIMEOUT_SECONDS * 10 )) \
            || fail "Timed out waiting for worker group $group at $marker"
        sleep 0.1
        ((ticks += 1))
    done
done

wait_for_markers() {
    local marker_dir="$1" timeout="$2" label="$3" ticks=0
    while true; do
        local all_ready=1
        for group in 1 2 3 4 5 6; do
            if [[ ! -f "$marker_dir/group-${group}" ]]; then
                all_ready=0
                break
            fi
        done
        (( all_ready == 1 )) && return 0
        [[ ! -f "$SESSION_DIR/abort" ]] || fail "Worker failure while waiting for $label."
        (( ticks < timeout * 10 )) || fail "Timed out waiting for $label."
        sleep 0.1
        ((ticks += 1))
    done
}

for bus_count in "${bus_count_values[@]}"; do
    for run in $(seq 1 "$RUNS"); do
        run_dir="$SESSION_DIR/runs/bus-${bus_count}-run-${run}"
        mkdir -p "$run_dir/assignments" "$run_dir/ready" "$run_dir/workload-finished" "$run_dir/finished"
        for group in 1 2 3 4 5 6; do
            : > "$run_dir/assignments/group-${group}.txt"
        done
        group_slots=(0 0 0 0 0 0 0)
        for bus_index in $(seq 1 "$bus_count"); do
            group=$(((bus_index - 1) % 6 + 1))
            bus_id="bench-${bus_count}-r${run}-$(printf '%03d' "$bus_index")"
            group_slots[$group]=$((group_slots[$group] + 1))
            printf '%s\t%s\n' "$bus_id" "${group_slots[$group]}" \
                >> "$run_dir/assignments/group-${group}.txt"
            host_metadata="$SESSION_DIR/workers/group-${group}-host.txt"
            client_hostname="$(sed -n 's/^hostname=//p' "$host_metadata" | head -n 1)"
            cores="$(sed -n 's/^logical_cpu_count=//p' "$host_metadata" | head -n 1)"
            printf '%s,%s,%s,%s,%s,%s,%s\n' "$bus_count" "$run" "$group" "$bus_id" \
                "$(sed -n 's/^client_ip=//p' "$host_metadata" | head -n 1)" \
                "$client_hostname" "$cores" >> "$allocation_output"
        done

        echo "Preparing $bus_count clients, run $run/$RUNS..."
        wait_for_markers "$run_dir/ready" "$STARTUP_TIMEOUT_SECONDS" "all clients to register"
        start_ns="$(python3 -c 'import time; print(time.monotonic_ns())')"
        touch "$run_dir/start.signal"
        wait_for_markers "$run_dir/workload-finished" \
            "$CLIENT_COMPLETION_TIMEOUT_SECONDS" "all client workloads to finish"
        end_ns="$(python3 -c 'import time; print(time.monotonic_ns())')"
        duration_seconds="$(python3 -c "print(($end_ns - $start_ns) / 1_000_000_000.0)")"
        touch "$run_dir/complete.signal"
        wait_for_markers "$run_dir/finished" "$STARTUP_TIMEOUT_SECONDS" "clients to exit cleanly"

        raw_files=()
        for bus_index in $(seq 1 "$bus_count"); do
            bus_id="bench-${bus_count}-r${run}-$(printf '%03d' "$bus_index")"
            raw_files+=("$SESSION_DIR/raw/bus-${bus_count}-run-${run}/${bus_id}.csv")
        done
        python3 "$ROOT_DIR/scripts/aggregate-benchmark.py" \
            --bus-count "$bus_count" --run "$run" \
            --image-count "$IMAGE_COUNT" --duration-seconds "$duration_seconds" \
            --raw-output "$raw_output" --summary-output "$summary_output" \
            "${raw_files[@]}"
        echo "Finished $bus_count clients, run $run: $duration_seconds seconds"
    done
done

for group in 1 2 3 4 5 6; do
    marker="$SESSION_DIR/workers/group-${group}.finished"
    ticks=0
    while [[ ! -f "$marker" ]]; do
        [[ ! -f "$SESSION_DIR/abort" ]] || fail "Worker group $group failed."
        (( ticks < WORKER_STARTUP_TIMEOUT_SECONDS * 10 )) || fail "Timed out waiting for worker group $group to finish."
        sleep 0.1
        ((ticks += 1))
    done
done

python3 "$ROOT_DIR/scripts/generate-lab-benchmark-report.py" \
    --raw "$raw_output" --summary "$summary_output" --allocation "$allocation_output" \
    --out-dir "$SESSION_DIR/report"
touch "$SESSION_DIR/complete"
trap - EXIT
echo "Distributed benchmark complete."
echo "Raw messages: $raw_output"
echo "Run aggregates: $summary_output"
echo "Host allocation: $allocation_output"
echo "Plots and Excel workbook: $SESSION_DIR/report"
