#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER_HOST="${1:-142.108.81.12}"
source "$ROOT_DIR/scripts/lab-run-common.sh"
lab_init_run_context
LOG_DIR="${LOG_DIR:-$LAB_HOST_RUN_DIR/server}"
STORAGE_ROOT="${STORAGE_ROOT:-$ROOT_DIR/storage/lab/$LAB_RUN_ID/$LAB_HOST_NAME/server}"

if [[ ! "$SERVER_HOST" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "Usage: $0 <server-host-ip-or-name>" >&2
    exit 2
fi

for jar in "$ROOT_DIR/broker/build/libs/broker.jar" "$ROOT_DIR/server/build/libs/server.jar"; do
    if [[ ! -f "$jar" ]]; then
        echo "Missing $jar. Build the project first with ./gradlew build." >&2
        exit 1
    fi
done

mkdir -p "$LOG_DIR" "$STORAGE_ROOT"
broker_config="$LOG_DIR/broker.cfg"
server_config="$LOG_DIR/server.cfg"
printf 'Registry.Endpoints = tcp -h %s -p 10000\nIce.Default.Host = %s\n' \
    "$SERVER_HOST" "$SERVER_HOST" > "$broker_config"
printf 'Service.Endpoints = tcp -h %s -p 8000\nBrokerRegistry.Proxy = BrokerRegistry: tcp -h %s -p 10000\nIce.Default.Host = %s\nIce.ThreadPool.Server.Size=4\nIce.MessageSizeMax=10000\n' \
    "$SERVER_HOST" "$SERVER_HOST" "$SERVER_HOST" > "$server_config"
lab_record_config "server" "$(cat <<EOF
Server address: $SERVER_HOST
Logs: $LOG_DIR
Image storage: $STORAGE_ROOT
Broker config: Registry.Endpoints=tcp -h $SERVER_HOST -p 10000; Ice.Default.Host=$SERVER_HOST
Server config: Service.Endpoints=tcp -h $SERVER_HOST -p 8000; BrokerRegistry.Proxy=tcp -h $SERVER_HOST -p 10000; Ice.Default.Host=$SERVER_HOST; Ice.ThreadPool.Server.Size=4; Ice.MessageSizeMax=10000
EOF
)"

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

wait_for_log() {
    local pid="$1" log="$2" marker="$3" name="$4"
    for _ in $(seq 1 60); do
        if grep -Fq "$marker" "$log"; then
            return 0
        fi
        if ! kill -0 "$pid" 2>/dev/null; then
            echo "$name exited; inspect $log" >&2
            return 1
        fi
        sleep 1
    done
    echo "Timed out waiting for $name; inspect $log" >&2
    return 1
}

java -jar "$ROOT_DIR/broker/build/libs/broker.jar" "--Ice.Config=$broker_config" \
    > "$LOG_DIR/broker.log" 2>&1 &
broker_pid=$!
wait_for_log "$broker_pid" "$LOG_DIR/broker.log" "Broker registry running" "broker"

java -Dstorage.root="$STORAGE_ROOT" -jar "$ROOT_DIR/server/build/libs/server.jar" \
    "--config=$server_config" > "$LOG_DIR/server.log" 2>&1 &
server_pid=$!
wait_for_log "$server_pid" "$LOG_DIR/server.log" \
    "Control center registered with broker" "server"

echo "Broker and server ready at $SERVER_HOST."
echo "Logs: $LOG_DIR"
echo "Image storage: $STORAGE_ROOT"
echo "Press Ctrl-C to stop the broker and server."
wait "$server_pid"
