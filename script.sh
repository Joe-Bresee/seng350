#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

IMAGE_COUNT="${IMAGE_COUNT:-600}"
FREQUENCY_MS="${FREQUENCY_MS:-200}"
CRITICAL_PERCENTAGE="${CRITICAL_PERCENTAGE:-0}"
RISK_PERCENTAGE="${RISK_PERCENTAGE:-0}"
NORMAL_PERCENTAGE="${NORMAL_PERCENTAGE:-0}"
BUS_COUNT="${BUS_COUNT:-3}"
RUN_ID="$(date +%Y%m%d-%H%M%S)-$$"
HOST_NAME="$(hostname -s | tr -cd 'A-Za-z0-9._-')"
LOG_DIR="${LOG_DIR:-experiments/script-run/${HOST_NAME}/${RUN_ID}}"
STORAGE_ROOT="${STORAGE_ROOT:-storage/script-run/${HOST_NAME}/${RUN_ID}}"
STARTUP_TIMEOUT_SECONDS="${STARTUP_TIMEOUT_SECONDS:-30}"

if ! [[ "$IMAGE_COUNT" =~ ^[1-9][0-9]*$ && "$FREQUENCY_MS" =~ ^[0-9]+$ \
        && "$BUS_COUNT" =~ ^[1-9][0-9]*$ \
        && "$CRITICAL_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ \
        && "$RISK_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ \
        && "$NORMAL_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ \
        && "$STARTUP_TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ ]] \
        || (( CRITICAL_PERCENTAGE + RISK_PERCENTAGE + NORMAL_PERCENTAGE > 100 )); then
    echo "IMAGE_COUNT/BUS_COUNT/STARTUP_TIMEOUT_SECONDS must be positive." >&2
    echo "FREQUENCY_MS must be non-negative; critical, risk, and normal percentages must total at most 100." >&2
    exit 2
fi

if [[ -z "${CLIENT_COMPLETION_TIMEOUT_SECONDS:-}" ]]; then
    CLIENT_COMPLETION_TIMEOUT_SECONDS=$((IMAGE_COUNT * FREQUENCY_MS / 1000
        + STARTUP_TIMEOUT_SECONDS + 30))
fi
if ! [[ "$CLIENT_COMPLETION_TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ ]]; then
    echo "CLIENT_COMPLETION_TIMEOUT_SECONDS must be a positive integer." >&2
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
display_pids=()

cleanup() {
    local pid
    for pid in "${client_pids[@]}" "${display_pids[@]}" "$server_pid" "$broker_pid"; do
        if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null || true
        fi
    done
    for pid in "${client_pids[@]}" "${display_pids[@]}" "$server_pid" "$broker_pid"; do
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
    local timeout="${5:-$STARTUP_TIMEOUT_SECONDS}"
    local elapsed=0
    while (( elapsed < timeout )); do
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

for display_id in occ-ci-1 occ-ci-2; do
    java -Djava.awt.headless=true -jar display/build/libs/display.jar "$display_id" \
        > "$LOG_DIR/display-${display_id}.log" 2>&1 &
    display_pids+=("$!")
done
for index in 1 2; do
    display_id="occ-ci-${index}"
    wait_for_log "${display_pids[$((index - 1))]}" "$LOG_DIR/display-${display_id}.log" \
        "OCC display ready: station=${display_id}" "OCC display ${display_id}"
done

echo "Running $BUS_COUNT clients; logs: $LOG_DIR"
for index in $(seq 1 "$BUS_COUNT"); do
    bus_id="script-${index}"
    java -Djava.awt.headless=true -jar client/build/libs/client.jar \
        "$bus_id" "$IMAGE_COUNT" "$FREQUENCY_MS" "$CRITICAL_PERCENTAGE" \
        "" "$start_signal" "$RISK_PERCENTAGE" "$completion_signal" \
        "$NORMAL_PERCENTAGE" \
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
        "$LOG_DIR/client-script-${index}.log" "Client workload finished: bus=script-${index}" \
        "client script-${index}" "$CLIENT_COMPLETION_TIMEOUT_SECONDS"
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
