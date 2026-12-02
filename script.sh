#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

IMAGE_COUNT="${IMAGE_COUNT:-600}"
FREQUENCY_MS="${FREQUENCY_MS:-200}"
CRITICAL_PERCENTAGE="${CRITICAL_PERCENTAGE:-0}"
RISK_PERCENTAGE="${RISK_PERCENTAGE:-0}"
BUS_COUNT="${BUS_COUNT:-3}"
RUN_ID="$(date +%Y%m%d-%H%M%S)"
LOG_DIR="${LOG_DIR:-experiments/script-run-${RUN_ID}}"
STORAGE_ROOT="${STORAGE_ROOT:-storage/script-run-${RUN_ID}}"
STARTUP_TIMEOUT_SECONDS="${STARTUP_TIMEOUT_SECONDS:-30}"

if (( IMAGE_COUNT < 1 || FREQUENCY_MS < 0 || BUS_COUNT < 1
        || CRITICAL_PERCENTAGE < 0 || CRITICAL_PERCENTAGE > 100
        || RISK_PERCENTAGE < 0 || RISK_PERCENTAGE > 100
        || CRITICAL_PERCENTAGE + RISK_PERCENTAGE > 100
        || STARTUP_TIMEOUT_SECONDS < 1 )); then
    echo "IMAGE_COUNT/BUS_COUNT/STARTUP_TIMEOUT_SECONDS must be positive." >&2
    echo "FREQUENCY_MS must be non-negative; critical and risk percentages must total at most 100." >&2
    exit 2
fi

mkdir -p "$LOG_DIR" "$STORAGE_ROOT"
start_signal="$LOG_DIR/start.signal"
completion_signal="$LOG_DIR/completion.signal"
rm -f "$start_signal" "$completion_signal"
./gradlew build

broker_pid=""
server_pid=""
client_pids=()

cleanup() {
    local pid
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
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

wait_for_log() {
    local pid="$1"
    local log_file="$2"
    local expected="$3"
    local description="$4"
    local elapsed=0
    while (( elapsed < STARTUP_TIMEOUT_SECONDS )); do
        if grep -Fq "$expected" "$log_file"; then
            return 0
        fi
        if ! kill -0 "$pid" 2>/dev/null; then
            echo "$description exited during startup; see $log_file" >&2
            return 1
        fi
        sleep 1
        ((elapsed += 1))
    done
    echo "Timed out waiting for $description; see $log_file" >&2
    return 1
}

java -jar broker/build/libs/broker.jar > "$LOG_DIR/broker.log" 2>&1 &
broker_pid=$!
wait_for_log "$broker_pid" "$LOG_DIR/broker.log" "Broker registry running" "broker"

java -Dstorage.root="$STORAGE_ROOT" -jar server/build/libs/server.jar \
    > "$LOG_DIR/server.log" 2>&1 &
server_pid=$!
wait_for_log "$server_pid" "$LOG_DIR/server.log" \
    "Control center registered with broker" "central server"

echo "Running $BUS_COUNT clients; logs: $LOG_DIR"
for index in $(seq 1 "$BUS_COUNT"); do
    bus_id="script-${index}"
    java -Djava.awt.headless=true -jar client/build/libs/client.jar \
        "$bus_id" "$IMAGE_COUNT" "$FREQUENCY_MS" "$CRITICAL_PERCENTAGE" \
        "" "$start_signal" "$RISK_PERCENTAGE" "$completion_signal" \
        > "$LOG_DIR/client-${bus_id}.log" 2>&1 &
    client_pids+=("$!")
done

for index in $(seq 1 "$BUS_COUNT"); do
    wait_for_log "${client_pids[$((index - 1))]}" \
        "$LOG_DIR/client-script-${index}.log" "Client ready: bus=script-${index}" \
        "client script-${index}"
done
touch "$start_signal"

for index in $(seq 1 "$BUS_COUNT"); do
    wait_for_log "${client_pids[$((index - 1))]}" \
        "$LOG_DIR/client-script-${index}.log" "Client complete: bus=script-${index}" \
        "client script-${index}"
done
touch "$completion_signal"

client_status=0
for pid in "${client_pids[@]}"; do
    wait "$pid" || client_status=1
done
client_pids=()
if (( client_status != 0 )); then
    echo "One or more clients failed; inspect $LOG_DIR" >&2
    exit "$client_status"
fi

for index in $(seq 1 "$BUS_COUNT"); do
    grep 'Client summary:' "$LOG_DIR/client-script-${index}.log"
done
echo "Experiment completed successfully. Images: $STORAGE_ROOT"
