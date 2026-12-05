#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST_GROUP="${1:-}"
if [[ "$HOST_GROUP" == "auto" ]]; then
    CLIENT_HOST="$(hostname -s)"
    SERVER_HOST="${2:-}"
    IMAGE_COUNT="${3:-100}"
    FREQUENCY_MS="${4:-200}"
    CRITICAL_PERCENTAGE="${5:-50}"
    RISK_PERCENTAGE="${6:-10}"
    NORMAL_PERCENTAGE="${7:-0}"
    case "$CLIENT_HOST" in
        elw-b238-07) HOST_GROUP=1 ;;
        elw-b238-06) HOST_GROUP=2 ;;
        elw-b238-05) HOST_GROUP=3 ;;
        elw-b238-04) HOST_GROUP=4 ;;
        elw-b238-03) HOST_GROUP=5 ;;
        elw-b238-02) HOST_GROUP=6 ;;
        *) HOST_GROUP="" ;;
    esac
else
    CLIENT_HOST="${2:-}"
    SERVER_HOST="${3:-}"
    IMAGE_COUNT="${4:-100}"
    FREQUENCY_MS="${5:-200}"
    CRITICAL_PERCENTAGE="${6:-50}"
    RISK_PERCENTAGE="${7:-10}"
    NORMAL_PERCENTAGE="${8:-0}"
fi
CLIENT_CALLBACK_BASE_PORT="${CLIENT_CALLBACK_BASE_PORT:-41000}"
TOTAL_BUS="${TOTAL_BUS:-}"
source "$ROOT_DIR/scripts/lab-run-common.sh"

fail() {
    echo "Error: $*" >&2
    exit 2
}

[[ "$HOST_GROUP" =~ ^[1-6]$ ]] || fail "Usage: $0 auto <server-host-ip> [image-count] [frequency-ms] [critical-percent] [risk-percent] [normal-percent] OR $0 <host-group-1..6> <client-host-ip> <server-host-ip> [image-count] [frequency-ms] [critical-percent] [risk-percent] [normal-percent]"
[[ "$CLIENT_HOST" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Provide this machine's reachable IP/hostname as argument 2."
[[ "$SERVER_HOST" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Provide the server's reachable IP/hostname as argument 3."
[[ "$IMAGE_COUNT" =~ ^[1-9][0-9]*$ ]] || fail "image-count must be positive."
[[ "$FREQUENCY_MS" =~ ^[0-9]+$ ]] || fail "frequency-ms must be non-negative."
[[ "$CRITICAL_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ ]] || fail "Invalid critical percentage."
[[ "$RISK_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ ]] || fail "Invalid risk percentage."
[[ "$NORMAL_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ ]] || fail "Invalid normal percentage."
(( CRITICAL_PERCENTAGE + RISK_PERCENTAGE + NORMAL_PERCENTAGE <= 100 )) || fail "Critical, risk, and normal percentages exceed 100."
[[ -z "${NUM_BUS:-}" ]] || fail "NUM_BUS is no longer supported; set TOTAL_BUS to the fleet size."
[[ "$TOTAL_BUS" =~ ^[1-9][0-9]*$ ]] || fail "Set TOTAL_BUS to a positive fleet size."
[[ "$CLIENT_CALLBACK_BASE_PORT" =~ ^[1-9][0-9]*$ ]] \
    || fail "CLIENT_CALLBACK_BASE_PORT must be a valid TCP port."
(( ${#CLIENT_CALLBACK_BASE_PORT} <= 5 )) \
    && (( CLIENT_CALLBACK_BASE_PORT <= 65535 )) || fail "CLIENT_CALLBACK_BASE_PORT must be between 1 and 65535."
(( ${#TOTAL_BUS} <= 5 )) || fail "TOTAL_BUS exceeds the available TCP callback-port range."
(( TOTAL_BUS <= 65536 - CLIENT_CALLBACK_BASE_PORT )) \
    || fail "TOTAL_BUS exceeds the available TCP callback-port range starting at $CLIENT_CALLBACK_BASE_PORT."
per_group=$((TOTAL_BUS / 6))
remainder=$((TOTAL_BUS % 6))
HOST_BUS_COUNT="$per_group"
(( HOST_GROUP <= remainder )) && ((HOST_BUS_COUNT += 1))
clients_before_group=$(((HOST_GROUP - 1) * per_group))
if (( HOST_GROUP - 1 < remainder )); then
    clients_before_group=$((clients_before_group + HOST_GROUP - 1))
else
    clients_before_group=$((clients_before_group + remainder))
fi
callback_port_start=$((CLIENT_CALLBACK_BASE_PORT + clients_before_group))
lab_init_run_context
LOG_DIR="${LOG_DIR:-$LAB_HOST_RUN_DIR/clients-group-$HOST_GROUP}"

client_jar="$ROOT_DIR/client/build/libs/client.jar"
[[ -f "$client_jar" ]] || fail "Missing $client_jar; build on this machine first with ./gradlew build."
mkdir -p "$LOG_DIR"
METRICS_DIR="${METRICS_DIR:-$LOG_DIR/raw-metrics}"
if [[ "$METRICS_DIR" != /* ]]; then
    METRICS_DIR="$ROOT_DIR/$METRICS_DIR"
fi
mkdir -p "$METRICS_DIR"
client_config="$LOG_DIR/client.cfg"
printf 'BrokerRegistry.Proxy = BrokerRegistry: tcp -h %s -p 10000\nIce.Default.Host = %s\nIce.MessageSizeMax=10000\n' \
    "$SERVER_HOST" "$CLIENT_HOST" > "$client_config"
client_config_details="$(cat <<EOF
Host group: $HOST_GROUP
Client address: $CLIENT_HOST
Server address: $SERVER_HOST
Clients on this host: $HOST_BUS_COUNT
Fleet client target: $TOTAL_BUS
Image count per client: $IMAGE_COUNT
Frequency (ms): $FREQUENCY_MS
Critical percentage: $CRITICAL_PERCENTAGE
Risk percentage: $RISK_PERCENTAGE
Normal percentage: $NORMAL_PERCENTAGE
Callback base port: $CLIENT_CALLBACK_BASE_PORT
Logs: $LOG_DIR
Raw metrics CSVs: $METRICS_DIR
Client config: BrokerRegistry.Proxy=tcp -h $SERVER_HOST -p 10000; Ice.Default.Host=$CLIENT_HOST; Ice.MessageSizeMax=10000
Client instances:
EOF
)"
for ((slot = 1; slot <= HOST_BUS_COUNT; slot++)); do
    bus_id="lab-bus-g${HOST_GROUP}-${slot}"
    callback_port=$((callback_port_start + slot - 1))
    client_config_details+=$'\n  '"$bus_id: callback port $callback_port"
done
lab_record_config "clients" "$client_config_details"

if (( HOST_BUS_COUNT == 0 )); then
    echo "No clients assigned to host group $HOST_GROUP for TOTAL_BUS=$TOTAL_BUS."
    exit 0
fi

pids=()
bus_ids=()
cleanup() {
    local pid
    for pid in "${pids[@]}"; do
        if kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null || true
        fi
    done
    for pid in "${pids[@]}"; do
        wait "$pid" 2>/dev/null || true
    done
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

for ((slot = 1; slot <= HOST_BUS_COUNT; slot++)); do
    bus_id="lab-bus-g${HOST_GROUP}-${slot}"
    callback_port=$((callback_port_start + slot - 1))
    metrics_csv="$METRICS_DIR/${bus_id}.csv"
    bus_ids+=("$bus_id")
    (
        cd "$LOG_DIR"
        exec java -Djava.awt.headless=true \
            -Dclient.callback.host="$CLIENT_HOST" \
            -Dclient.callback.port="$callback_port" \
            -jar "$client_jar" "$bus_id" "$IMAGE_COUNT" "$FREQUENCY_MS" \
            "$CRITICAL_PERCENTAGE" "$metrics_csv" "" "$RISK_PERCENTAGE" "" \
            "$NORMAL_PERCENTAGE"
    ) > "$LOG_DIR/${bus_id}.log" 2>&1 &
    pids+=("$!")
done

echo "Started $HOST_BUS_COUNT clients on host group $HOST_GROUP at $CLIENT_HOST."
echo "Bus IDs: ${bus_ids[*]}"
echo "Logs: $LOG_DIR"

status=0
for index in "${!pids[@]}"; do
    pid="${pids[$index]}"
    bus_id="${bus_ids[$index]}"
    if wait "$pid"; then
        grep -F "Client summary: bus=$bus_id " "$LOG_DIR/${bus_id}.log" || status=1
    else
        echo "Client $bus_id failed; inspect $LOG_DIR/${bus_id}.log" >&2
        status=1
    fi
done
pids=()
exit "$status"
