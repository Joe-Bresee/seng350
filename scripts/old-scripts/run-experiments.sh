#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

IMAGE_COUNT="${IMAGE_COUNT:-600}"
RUNS="${RUNS:-3}"
FREQUENCY_MS="${FREQUENCY_MS:-0}"
OUTPUT_CSV="${OUTPUT_CSV:-experiments/results.csv}"

mkdir -p "$(dirname "$OUTPUT_CSV")"
printf 'thread_pool_size,run,client,messages,archived,archive_success_rate,' > "$OUTPUT_CSV"
printf 'notification_expected,notification_delivered,notification_delivery_rate,' >> "$OUTPUT_CSV"
printf 'notification_message_success_rate,general_interest_expected,' >> "$OUTPUT_CSV"
printf 'general_interest_delivered,mean_ack_latency_ms,latency_stddev_ms,' >> "$OUTPUT_CSV"
printf 'throughput_msg_per_sec\n' >> "$OUTPUT_CSV"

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
            if [[ -z "$summary" ]]; then
                echo "Missing Client summary in $client_log" >&2
                exit 1
            fi
            summary_value() {
                local key="$1"
                local value
                value=$(printf '%s\n' "$summary" | sed -n "s/.*${key}=\\([^ ]*\\).*/\\1/p")
                if [[ ! "$value" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
                    echo "Missing or invalid $key in $client_log: ${value:-<empty>}" >&2
                    exit 1
                fi
                printf '%s' "$value"
            }
            messages=$(summary_value messages)
            archived=$(summary_value archived)
            archive_success_rate=$(summary_value archiveSuccessRate)
            notification_expected=$(summary_value notificationExpected)
            notification_delivered=$(summary_value notificationDelivered)
            notification_delivery_rate=$(summary_value notificationDeliveryRate)
            notification_message_success_rate=$(summary_value notificationMessageSuccessRate)
            general_interest_expected=$(summary_value generalInterestExpected)
            general_interest_delivered=$(summary_value generalInterestDelivered)
            mean_latency=$(summary_value meanAcknowledgementLatencyMs)
            latency_stddev=$(summary_value latencyStdDevMs)
            throughput=$(summary_value throughput)
            printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
                "$size" "$run" "$bus_id" "$messages" "$archived" \
                "$archive_success_rate" "$notification_expected" "$notification_delivered" \
                "$notification_delivery_rate" "$notification_message_success_rate" \
                "$general_interest_expected" "$general_interest_delivered" "$mean_latency" \
                "$latency_stddev" "$throughput" >> "$OUTPUT_CSV"
        done
        client_pids=()
        cleanup
    done
done

echo "Experiment results written to $OUTPUT_CSV"