#!/usr/bin/env bash
set -euo pipefail

IMAGE_COUNT="${IMAGE_COUNT:-600}"
RUNS="${RUNS:-3}"
FREQUENCY_MS="${FREQUENCY_MS:-0}"
OUTPUT_CSV="${OUTPUT_CSV:-experiments/results.csv}"

mkdir -p "$(dirname "$OUTPUT_CSV")"
printf 'thread_pool_size,run,client,average_send_latency_ms,throughput_msg_per_sec\n' > "$OUTPUT_CSV"

broker_pid=""
server_pid=""
client_pids=()
cleanup() {
    for pid in "${client_pids[@]}" "$server_pid" "$broker_pid"; do
        if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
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

for size in 1 4 8 12; do
    for run in $(seq 1 "$RUNS"); do
        log_file="experiments/server-${size}-${run}.log"
        java -jar broker/build/libs/broker.jar > "experiments/broker-${size}-${run}.log" 2>&1 &
        broker_pid=$!
        for _ in $(seq 1 30); do
            if grep -Fq "Broker registry running" "experiments/broker-${size}-${run}.log"; then
                break
            fi
            if ! kill -0 "$broker_pid" 2>/dev/null; then
                echo "Broker exited during startup; inspect experiments/broker-${size}-${run}.log" >&2
                exit 1
            fi
            sleep 1
        done
        if ! grep -Fq "Broker registry running" "experiments/broker-${size}-${run}.log"; then
            echo "Timed out waiting for broker; inspect experiments/broker-${size}-${run}.log" >&2
            exit 1
        fi
        storage_root="storage/experiments-${size}-${run}"
        java -Dstorage.root="$storage_root" -jar server/build/libs/server.jar \
            "--config=server-threadpool-${size}.cfg" > "$log_file" 2>&1 &
        server_pid=$!
        for _ in $(seq 1 30); do
            if grep -Fq "Control center registered with broker" "$log_file"; then
                break
            fi
            if ! kill -0 "$server_pid" 2>/dev/null; then
                echo "Server exited during startup; inspect $log_file" >&2
                exit 1
            fi
            sleep 1
        done
        if ! grep -Fq "Control center registered with broker" "$log_file"; then
            echo "Timed out waiting for server; inspect $log_file" >&2
            exit 1
        fi

        client_logs=()
        client_pids=()
        for bus_id in 1 2 3 4; do
            client_log="experiments/client-${size}-${run}-${bus_id}.log"
            client_logs+=("$client_log")
            java -Djava.awt.headless=true -jar client/build/libs/client.jar "$bus_id" "$IMAGE_COUNT" \
                "$FREQUENCY_MS" 100 > "$client_log" 2>&1 &
            client_pids+=("$!")
        done

        client_status=0
        for pid in "${client_pids[@]}"; do
            wait "$pid" || client_status=1
        done
        if (( client_status != 0 )); then
            echo "A client failed; inspect experiments/client-${size}-${run}-*.log" >&2
            exit "$client_status"
        fi
        for bus_id in 1 2 3 4; do
            client_log="${client_logs[$((bus_id - 1))]}"
            summary=$(grep 'Client summary:' "$client_log" | tail -n 1 || true)
            latency=$(printf '%s\n' "$summary" | sed -n 's/.*averageSendLatencyMs=\([^ ]*\).*/\1/p')
            throughput=$(printf '%s\n' "$summary" | sed -n 's/.*throughput=\([^ ]*\).*/\1/p')
            printf '%s,%s,%s,%s,%s\n' "$size" "$run" "$bus_id" \
                "${latency:-NA}" "${throughput:-NA}" >> "$OUTPUT_CSV"
        done
        client_pids=()
        cleanup
    done
done

echo "Experiment results written to $OUTPUT_CSV"