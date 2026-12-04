#!/usr/bin/env bash
set -euo pipefail

CONFIG_NAME="${1:-server.cfg}"
HOST_NAME="$(hostname -s | tr -cd 'A-Za-z0-9._-')"
RUN_ID="${RUN_ID:-$(date +%Y%m%d-%H%M%S)-$$}"
LOG_DIR="${LOG_DIR:-experiments/manual-server/$HOST_NAME/$RUN_ID}"
mkdir -p "$LOG_DIR"

broker_pid=""
server_pid=""
cleanup() {
    for pid in "$server_pid" "$broker_pid"; do
        if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null || true
        fi
    done
    for pid in "$server_pid" "$broker_pid"; do
        if [[ -n "$pid" ]]; then
            wait "$pid" 2>/dev/null || true
        fi
    done
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

java -jar broker/build/libs/broker.jar > "$LOG_DIR/broker.log" 2>&1 &
broker_pid=$!
for _ in $(seq 1 30); do
    if grep -Fq "Broker registry running" "$LOG_DIR/broker.log"; then
        break
    fi
    if ! kill -0 "$broker_pid" 2>/dev/null; then
        echo "Broker exited during startup; see $LOG_DIR/broker.log" >&2
        exit 1
    fi
    sleep 1
done
if ! grep -Fq "Broker registry running" "$LOG_DIR/broker.log"; then
    echo "Timed out waiting for broker; see $LOG_DIR/broker.log" >&2
    exit 1
fi

java -jar server/build/libs/server.jar "--config=${CONFIG_NAME}" &
server_pid=$!
wait "$server_pid"