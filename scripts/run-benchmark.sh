#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

BUS_COUNTS="${BUS_COUNTS:-10 50 100}"
RUNS="${RUNS:-1}"
IMAGE_COUNT="${IMAGE_COUNT:-100}"
FREQUENCY_MS="${FREQUENCY_MS:-0}"
CRITICAL_PERCENTAGE="${CRITICAL_PERCENTAGE:-50}"
RISK_PERCENTAGE="${RISK_PERCENTAGE:-10}"
STARTUP_TIMEOUT_SECONDS="${STARTUP_TIMEOUT_SECONDS:-30}"
HOST_NAME="$(hostname -s | tr -cd 'A-Za-z0-9._-')"
RUN_ID="$(date +%Y%m%d-%H%M%S)-$$"
SESSION_DIR="experiments/benchmark/${HOST_NAME}/${RUN_ID}"
OUTPUT_CSV="${OUTPUT_CSV:-$SESSION_DIR/benchmark.csv}"
AGGREGATE_CSV="${AGGREGATE_CSV:-${OUTPUT_CSV%.csv}-summary.csv}"
RAW_DIR="${RAW_DIR:-${OUTPUT_CSV%.csv}-raw}"
LOG_DIR="${LOG_DIR:-$SESSION_DIR/logs}"

if ! [[ "$RUNS" =~ ^[1-9][0-9]*$ && "$IMAGE_COUNT" =~ ^[1-9][0-9]*$ \
        && "$FREQUENCY_MS" =~ ^[0-9]+$ && "$STARTUP_TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ \
        && "$CRITICAL_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ \
        && "$RISK_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ ]] \
        || (( CRITICAL_PERCENTAGE + RISK_PERCENTAGE > 100 )); then
    echo "RUNS, IMAGE_COUNT, and STARTUP_TIMEOUT_SECONDS must be positive integers." >&2
    echo "FREQUENCY_MS must be non-negative and critical/risk percentages must total at most 100." >&2
    exit 2
fi

if [[ -z "${CLIENT_COMPLETION_TIMEOUT_SECONDS:-}" ]]; then
    CLIENT_COMPLETION_TIMEOUT_SECONDS=$((IMAGE_COUNT * FREQUENCY_MS / 1000
        + STARTUP_TIMEOUT_SECONDS + 300))
fi
if ! [[ "$CLIENT_COMPLETION_TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ ]]; then
    echo "CLIENT_COMPLETION_TIMEOUT_SECONDS must be a positive integer." >&2
    exit 2
fi

read -r -a bus_count_values <<< "$BUS_COUNTS"
if (( ${#bus_count_values[@]} == 0 )); then
    echo "BUS_COUNTS must contain at least one positive integer." >&2
    exit 2
fi
for bus_count in "${bus_count_values[@]}"; do
    if ! [[ "$bus_count" =~ ^[1-9][0-9]*$ ]]; then
        echo "Invalid bus count: $bus_count" >&2
        exit 2
    fi
done

if [[ "$OUTPUT_CSV" == "$AGGREGATE_CSV" ]]; then
    echo "OUTPUT_CSV and AGGREGATE_CSV must refer to different files." >&2
    exit 2
fi

mkdir -p "$(dirname "$OUTPUT_CSV")" "$(dirname "$AGGREGATE_CSV")" "$RAW_DIR" "$LOG_DIR"
{
printf 'bus_count,run,bus_id,sequence,message_id,tag,latency_ms,jitter_ms,success,'
printf 'archive_success,notification_expected,notification_delivered,notification_success,'
printf 'throughput_msg_per_sec,success_rate,archive_success_rate\n'
} > "$OUTPUT_CSV"
{
printf 'bus_count,run,dispatched,archived,archive_success_rate,notifications_expected,'
printf 'notifications_delivered,notification_success_rate,notification_message_success_rate,'
printf 'general_interest_expected,'
printf 'general_interest_delivered,general_interest_delivery_rate,duration_seconds,'
printf 'throughput_msg_per_sec,mean_ack_latency_ms,p95_ack_latency_ms,latency_stddev_ms,'
printf 'mean_jitter_ms,p95_jitter_ms,jitter_stddev_ms,'
printf 'critical_count,critical_mean_ack_latency_ms,critical_p95_ack_latency_ms,'
printf 'critical_latency_stddev_ms,risk_count,risk_mean_ack_latency_ms,'
printf 'risk_p95_ack_latency_ms,risk_latency_stddev_ms\n'
} > "$AGGREGATE_CSV"

broker_pid=""
server_pid=""
client_pids=()
cleanup() {
    for pid in "${client_pids[@]}" "$server_pid" "$broker_pid"; do
        if [[ -n "$pid" ]]; then
            kill "$pid" 2>/dev/null || true
        fi
    done
    for pid in "${client_pids[@]}" "$server_pid" "$broker_pid"; do
        if [[ -n "$pid" ]]; then
            wait "$pid" 2>/dev/null || true
        fi
    done
    client_pids=()
    server_pid=""
    broker_pid=""
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

wait_for_log() {
    local pid="$1"
    local log_file="$2"
    local expected="$3"
    local description="$4"
    local timeout="${5:-$STARTUP_TIMEOUT_SECONDS}"
    for _ in $(seq 1 "$timeout"); do
        if grep -Fq "$expected" "$log_file"; then
            return 0
        fi
        if ! kill -0 "$pid" 2>/dev/null; then
            echo "$description exited during startup; see $log_file" >&2
            return 1
        fi
        sleep 1
    done
    echo "Timed out waiting for $description; see $log_file" >&2
    return 1
}

for bus_count in "${bus_count_values[@]}"; do
    for run in $(seq 1 "$RUNS"); do
        signal_dir="$LOG_DIR/signals-${bus_count}-${run}"
        mkdir -p "$signal_dir"
        start_signal="$signal_dir/start"
        completion_signal="$signal_dir/complete"
        rm -f "$start_signal" "$completion_signal"
        java -jar broker/build/libs/broker.jar \
            > "$LOG_DIR/broker-${bus_count}-${run}.log" 2>&1 &
        broker_pid=$!
        wait_for_log "$broker_pid" "$LOG_DIR/broker-${bus_count}-${run}.log" \
            "Broker registry running" "broker"

        storage_root="storage/benchmark-${bus_count}-${run}"
        java -Dstorage.root="$storage_root" -jar server/build/libs/server.jar \
            > "$LOG_DIR/server-${bus_count}-${run}.log" 2>&1 &
        server_pid=$!
        wait_for_log "$server_pid" "$LOG_DIR/server-${bus_count}-${run}.log" \
            "Control center registered with broker" "central server"

        client_pids=()
        raw_files=()
        for index in $(seq 1 "$bus_count"); do
            bus_id="bus-${run}-${index}"
            raw_file="$RAW_DIR/${bus_count}-${run}-${bus_id}.csv"
            raw_files+=("$raw_file")
            java -Djava.awt.headless=true -Dbenchmark.quiet=true \
                -jar client/build/libs/client.jar \
                "$bus_id" "$IMAGE_COUNT" "$FREQUENCY_MS" "$CRITICAL_PERCENTAGE" \
                "$raw_file" "$start_signal" "$RISK_PERCENTAGE" "$completion_signal" \
                > "$LOG_DIR/client-${bus_count}-${run}-${bus_id}.log" 2>&1 &
            client_pids+=("$!")
        done

        for index in $(seq 1 "$bus_count"); do
            bus_id="bus-${run}-${index}"
            client_log="$LOG_DIR/client-${bus_count}-${run}-${bus_id}.log"
            wait_for_log "${client_pids[$((index - 1))]}" "$client_log" \
                "Client ready: bus=${bus_id}" "client ${bus_id}"
        done

        run_start_ns="$(python3 -c 'import time; print(time.monotonic_ns())')"
        touch "$start_signal"
        for index in $(seq 1 "$bus_count"); do
            bus_id="bus-${run}-${index}"
            client_log="$LOG_DIR/client-${bus_count}-${run}-${bus_id}.log"
            wait_for_log "${client_pids[$((index - 1))]}" "$client_log" \
                "Client workload finished: bus=${bus_id}" "client ${bus_id}" \
                "$CLIENT_COMPLETION_TIMEOUT_SECONDS"
        done
        run_end_ns="$(python3 -c 'import time; print(time.monotonic_ns())')"
        duration_seconds="$(python3 -c \
            "print(($run_end_ns - $run_start_ns) / 1_000_000_000.0)")"
        touch "$completion_signal"

        client_status=0
        for pid in "${client_pids[@]}"; do
            wait "$pid" || client_status=1
        done
        client_pids=()
        cleanup
        python3 scripts/aggregate-benchmark.py \
            --bus-count "$bus_count" --run "$run" \
            --image-count "$IMAGE_COUNT" \
            --duration-seconds "$duration_seconds" \
            --raw-output "$OUTPUT_CSV" \
            --summary-output "$AGGREGATE_CSV" "${raw_files[@]}"
        echo "Completed scale=$bus_count run=$run"
        if [[ "$client_status" -ne 0 ]]; then
            echo "One or more clients failed at scale=$bus_count run=$run; metrics were saved. See $LOG_DIR" >&2
            exit "$client_status"
        fi
    done
done

echo "Raw benchmark metrics written to $OUTPUT_CSV"
echo "Aggregate benchmark metrics written to $AGGREGATE_CSV"
