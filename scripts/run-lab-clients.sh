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
fi
CLIENT_CALLBACK_BASE_PORT="${CLIENT_CALLBACK_BASE_PORT:-41000}"
RUN_ID="${RUN_ID:-$(date +%Y%m%d-%H%M%S)-$$}"
HOST_NAME="$(hostname -s | tr -cd 'A-Za-z0-9._-')"
LOG_DIR="${LOG_DIR:-$ROOT_DIR/experiments/lab/$HOST_NAME/clients-group-${HOST_GROUP:-unknown}-$RUN_ID}"

fail() {
    echo "Error: $*" >&2
    exit 2
}

[[ "$HOST_GROUP" =~ ^[1-6]$ ]] || fail "Usage: $0 auto <server-host-ip> [image-count] [frequency-ms] [critical-percent] [risk-percent] OR $0 <host-group-1..6> <client-host-ip> <server-host-ip> [image-count] [frequency-ms] [critical-percent] [risk-percent]"
[[ "$CLIENT_HOST" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Provide this machine's reachable IP/hostname as argument 2."
[[ "$SERVER_HOST" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Provide the server's reachable IP/hostname as argument 3."
[[ "$IMAGE_COUNT" =~ ^[1-9][0-9]*$ ]] || fail "image-count must be positive."
[[ "$FREQUENCY_MS" =~ ^[0-9]+$ ]] || fail "frequency-ms must be non-negative."
[[ "$CRITICAL_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ ]] || fail "Invalid critical percentage."
[[ "$RISK_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ ]] || fail "Invalid risk percentage."
(( CRITICAL_PERCENTAGE + RISK_PERCENTAGE <= 100 )) || fail "Critical and risk percentages exceed 100."
(( CLIENT_CALLBACK_BASE_PORT + 23 <= 65535 )) || fail "Callback port range exceeds 65535."

client_jar="$ROOT_DIR/client/build/libs/client.jar"
[[ -f "$client_jar" ]] || fail "Missing $client_jar; build on this machine first with ./gradlew build."
mkdir -p "$LOG_DIR"
client_config="$LOG_DIR/client.cfg"
printf 'BrokerRegistry.Proxy = BrokerRegistry: tcp -h %s -p 10000\nIce.Default.Host = %s\nIce.MessageSizeMax=10000\n' \
    "$SERVER_HOST" "$CLIENT_HOST" > "$client_config"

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

for slot in 1 2 3 4; do
    client_number=$(((HOST_GROUP - 1) * 4 + slot))
    bus_id="lab-bus-${client_number}"
    callback_port=$((CLIENT_CALLBACK_BASE_PORT + client_number - 1))
    bus_ids+=("$bus_id")
    (
        cd "$LOG_DIR"
        exec java -Djava.awt.headless=true \
            -Dclient.callback.host="$CLIENT_HOST" \
            -Dclient.callback.port="$callback_port" \
            -jar "$client_jar" "$bus_id" "$IMAGE_COUNT" "$FREQUENCY_MS" \
            "$CRITICAL_PERCENTAGE" "" "" "$RISK_PERCENTAGE"
    ) > "$LOG_DIR/${bus_id}.log" 2>&1 &
    pids+=("$!")
done

echo "Started four clients on host group $HOST_GROUP at $CLIENT_HOST."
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
