#!/usr/bin/env bash
set -euo pipefail

BUS_COUNTS="${BUS_COUNTS:-10 50 100}"
RUNS="${RUNS:-1}"
IMAGE_COUNT="${IMAGE_COUNT:-100}"
FREQUENCY_MS="${FREQUENCY_MS:-0}"
CRITICAL_PERCENTAGE="${CRITICAL_PERCENTAGE:-50}"
OUTPUT_CSV="${OUTPUT_CSV:-experiments/benchmark.csv}"
RAW_DIR="${RAW_DIR:-${OUTPUT_CSV%.csv}-raw}"
LOG_DIR="${LOG_DIR:-experiments/benchmark-logs}"

mkdir -p "$(dirname "$OUTPUT_CSV")" "$RAW_DIR" "$LOG_DIR"
printf 'bus_count,run,bus_id,sequence,latency_ms,jitter_ms,success,throughput_msg_per_sec,success_rate\n' \
    > "$OUTPUT_CSV"

broker_pid=""
server_pid=""
cleanup() {
    for pid in "$server_pid" "$broker_pid"; do
        if [[ -n "$pid" ]]; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
        fi
    done
    server_pid=""
    broker_pid=""
}
trap cleanup EXIT INT TERM

for bus_count in $BUS_COUNTS; do
    for run in $(seq 1 "$RUNS"); do
        java -jar broker/build/libs/broker.jar \
            > "$LOG_DIR/broker-${bus_count}-${run}.log" 2>&1 &
        broker_pid=$!
        sleep 1

        storage_root="storage/benchmark-${bus_count}-${run}"
        java -Dstorage.root="$storage_root" -jar server/build/libs/server.jar \
            > "$LOG_DIR/server-${bus_count}-${run}.log" 2>&1 &
        server_pid=$!
        sleep 2

        client_pids=()
        raw_files=()
        for index in $(seq 1 "$bus_count"); do
            bus_id="bus-${run}-${index}"
            raw_file="$RAW_DIR/${bus_count}-${run}-${bus_id}.csv"
            raw_files+=("$raw_file")
            java -Djava.awt.headless=true -jar client/build/libs/client.jar \
                "$bus_id" "$IMAGE_COUNT" "$FREQUENCY_MS" "$CRITICAL_PERCENTAGE" "$raw_file" \
                > "$LOG_DIR/client-${bus_count}-${run}-${bus_id}.log" 2>&1 &
            client_pids+=("$!")
        done

        client_status=0
        for pid in "${client_pids[@]}"; do
            wait "$pid" || client_status=1
        done
        if [[ "$client_status" -ne 0 ]]; then
            echo "One or more clients failed at scale=$bus_count run=$run; see $LOG_DIR" >&2
            exit "$client_status"
        fi

        cleanup
        for raw_file in "${raw_files[@]}"; do
            tail -n +2 "$raw_file" | awk -v count="$bus_count" -v run="$run" \
                'BEGIN { FS = OFS = "," } { print count, run, $0 }' >> "$OUTPUT_CSV"
        done
        echo "Completed scale=$bus_count run=$run"
    done
done

echo "Raw benchmark metrics written to $OUTPUT_CSV"
