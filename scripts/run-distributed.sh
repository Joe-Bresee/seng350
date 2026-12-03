#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

SERVER_HOST="${SERVER_HOST:-}"
CLIENT_HOSTS="${CLIENT_HOSTS:-}"
OCC_DISPLAY_HOSTS="${OCC_DISPLAY_HOSTS:-}"
SSH_USER="${SSH_USER:-}"
IMAGE_COUNT="${IMAGE_COUNT:-100}"
FREQUENCY_MS="${FREQUENCY_MS:-200}"
CRITICAL_PERCENTAGE="${CRITICAL_PERCENTAGE:-50}"
RISK_PERCENTAGE="${RISK_PERCENTAGE:-10}"
BUSES_PER_HOST="${BUSES_PER_HOST:-6}"
STARTUP_TIMEOUT_SECONDS="${STARTUP_TIMEOUT_SECONDS:-60}"
CLIENT_COMPLETION_TIMEOUT_SECONDS="${CLIENT_COMPLETION_TIMEOUT_SECONDS:-$((IMAGE_COUNT * FREQUENCY_MS / 1000 + 180))}"
CLIENT_CALLBACK_BASE_PORT="${CLIENT_CALLBACK_BASE_PORT:-41000}"
DISPLAY_CALLBACK_BASE_PORT="${DISPLAY_CALLBACK_BASE_PORT:-42000}"
OCC_DISPLAY_DISPLAY="${OCC_DISPLAY_DISPLAY:-:0}"
OCC_DISPLAY_XAUTHORITY="${OCC_DISPLAY_XAUTHORITY:-}"
RUN_ID="${RUN_ID:-$(date +%Y%m%d-%H%M%S)-$$}"
LOG_DIR="${LOG_DIR:-experiments/distributed-${RUN_ID}}"
STORAGE_ROOT="${STORAGE_ROOT:-storage/distributed-${RUN_ID}}"
REMOTE_ROOT="${REMOTE_ROOT:-/tmp/seng350-${RUN_ID}}"
SSH_OPTIONS="${SSH_OPTIONS:--o BatchMode=yes -o ConnectTimeout=8}"

read -r -a client_hosts <<< "$CLIENT_HOSTS"
read -r -a display_hosts <<< "$OCC_DISPLAY_HOSTS"

fail() {
    echo "Error: $*" >&2
    exit 2
}

[[ -n "$SERVER_HOST" ]] || fail "Set SERVER_HOST to the server machine's reachable IP or hostname."
[[ "${#client_hosts[@]}" -eq 4 ]] || fail "CLIENT_HOSTS must contain exactly four hostnames/IPs."
[[ "${#display_hosts[@]}" -eq 2 ]] || fail "OCC_DISPLAY_HOSTS must contain exactly two hostnames/IPs."
[[ "$BUSES_PER_HOST" == "6" ]] || fail "This launcher is configured for six buses on each of four client hosts."
[[ "$SERVER_HOST" =~ ^[A-Za-z0-9._-]+$ ]] || fail "SERVER_HOST contains unsupported characters."
[[ "$SSH_USER" == "" || "$SSH_USER" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Invalid SSH_USER."
for host in "${client_hosts[@]}" "${display_hosts[@]}"; do
    [[ "$host" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Invalid host: $host"
done
for value in "$IMAGE_COUNT" "$BUSES_PER_HOST" "$STARTUP_TIMEOUT_SECONDS" \
             "$CLIENT_COMPLETION_TIMEOUT_SECONDS" "$CLIENT_CALLBACK_BASE_PORT" \
             "$DISPLAY_CALLBACK_BASE_PORT"; do
    [[ "$value" =~ ^[1-9][0-9]*$ ]] || fail "Expected a positive integer; got '$value'."
done
[[ "$FREQUENCY_MS" =~ ^[0-9]+$ ]] || fail "FREQUENCY_MS must be non-negative."
[[ "$CRITICAL_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ ]] || fail "Invalid CRITICAL_PERCENTAGE."
[[ "$RISK_PERCENTAGE" =~ ^([0-9]|[1-9][0-9]|100)$ ]] || fail "Invalid RISK_PERCENTAGE."
(( CRITICAL_PERCENTAGE + RISK_PERCENTAGE <= 100 )) || fail "Critical and risk percentages exceed 100."
[[ "$OCC_DISPLAY_DISPLAY" =~ ^:[0-9]+(\.[0-9]+)?$ ]] || fail "OCC_DISPLAY_DISPLAY must look like :0 or :0.0."
[[ "$OCC_DISPLAY_XAUTHORITY" == "" || "$OCC_DISPLAY_XAUTHORITY" =~ ^/[A-Za-z0-9._/-]+$ ]] \
    || fail "OCC_DISPLAY_XAUTHORITY must be an absolute path without spaces."
[[ "$REMOTE_ROOT" =~ ^/[A-Za-z0-9._/-]+$ ]] || fail "REMOTE_ROOT must be an absolute path without spaces."
[[ "$REMOTE_ROOT" != "/" && "$REMOTE_ROOT" != */.. && "$REMOTE_ROOT" != *"/../"* ]] \
    || fail "REMOTE_ROOT must be a dedicated non-root directory without parent traversal."
(( CLIENT_CALLBACK_BASE_PORT + 23 <= 65535 )) \
    || fail "CLIENT_CALLBACK_BASE_PORT leaves no room for all 24 callbacks."
(( DISPLAY_CALLBACK_BASE_PORT + 1 <= 65535 )) \
    || fail "DISPLAY_CALLBACK_BASE_PORT leaves no room for both display callbacks."

for jar in broker/build/libs/broker.jar server/build/libs/server.jar \
           client/build/libs/client.jar display/build/libs/display.jar; do
    [[ -f "$jar" ]] || fail "Missing $jar; build first with ./gradlew clean build."
done
command -v ssh >/dev/null || fail "ssh is required."
command -v scp >/dev/null || fail "scp is required."

mkdir -p "$LOG_DIR" "$STORAGE_ROOT"
temporary_dir="$(mktemp -d)"
broker_pid=""
server_pid=""
remote_targets=()
remote_pidfiles=()
remote_stop_commands=()
cleanup() {
    local index target pidfile expected_command
    for index in "${!remote_targets[@]}"; do
        target="${remote_targets[$index]}"
        pidfile="${remote_pidfiles[$index]}"
        expected_command="${remote_stop_commands[$index]}"
        ssh $SSH_OPTIONS "$target" \
            "bash '$REMOTE_ROOT/remote-agent.sh' stop '$REMOTE_ROOT' '$pidfile' '$expected_command'" \
            >/dev/null 2>&1 || true
    done
    for pid in "$server_pid" "$broker_pid"; do
        if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
        fi
    done
    rm -rf "$temporary_dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

remote_target() {
    if [[ -n "$SSH_USER" ]]; then
        printf '%s@%s' "$SSH_USER" "$1"
    else
        printf '%s' "$1"
    fi
}

ssh_run() {
    local target="$1"
    shift
    ssh $SSH_OPTIONS "$target" "$@"
}

write_config() {
    local path="$1" host="$2" kind="$3"
    case "$kind" in
        broker)
            printf 'Registry.Endpoints = tcp -p 10000\nIce.Default.Host = %s\n' "$host" > "$path"
            ;;
        server)
            printf 'Service.Endpoints = tcp -p 8000\nBrokerRegistry.Proxy = BrokerRegistry: tcp -h %s -p 10000\nIce.Default.Host = %s\nIce.ThreadPool.Server.Size=4\nIce.MessageSizeMax=10000\n' \
                "$SERVER_HOST" "$SERVER_HOST" > "$path"
            ;;
        client|display)
            printf 'BrokerRegistry.Proxy = BrokerRegistry: tcp -h %s -p 10000\nIce.Default.Host = %s\nIce.MessageSizeMax=10000\n' \
                "$SERVER_HOST" "$host" > "$path"
            ;;
    esac
}

write_config "$temporary_dir/broker.cfg" "$SERVER_HOST" broker
write_config "$temporary_dir/server.cfg" "$SERVER_HOST" server
java -jar broker/build/libs/broker.jar "--Ice.Config=$temporary_dir/broker.cfg" \
    > "$LOG_DIR/broker.log" 2>&1 &
broker_pid=$!
for _ in $(seq 1 "$STARTUP_TIMEOUT_SECONDS"); do
    grep -Fq "Broker registry running" "$LOG_DIR/broker.log" && break
    kill -0 "$broker_pid" 2>/dev/null || fail "Broker exited; see $LOG_DIR/broker.log."
    sleep 1
done
grep -Fq "Broker registry running" "$LOG_DIR/broker.log" \
    || fail "Timed out waiting for broker; see $LOG_DIR/broker.log."

java -Dstorage.root="$STORAGE_ROOT" -jar server/build/libs/server.jar \
    "--config=$temporary_dir/server.cfg" > "$LOG_DIR/server.log" 2>&1 &
server_pid=$!
for _ in $(seq 1 "$STARTUP_TIMEOUT_SECONDS"); do
    grep -Fq "Control center registered with broker" "$LOG_DIR/server.log" && break
    kill -0 "$server_pid" 2>/dev/null || fail "Server exited; see $LOG_DIR/server.log."
    sleep 1
done
grep -Fq "Control center registered with broker" "$LOG_DIR/server.log" \
    || fail "Timed out waiting for server; see $LOG_DIR/server.log."

stage_host() {
    local host="$1" role="$2" target config
    target="$(remote_target "$host")"
    config="$temporary_dir/${role}-${host}.cfg"
    write_config "$config" "$host" "$role"
    ssh_run "$target" "mkdir -p '$REMOTE_ROOT'"
    if [[ "$role" == "client" ]]; then
        ssh_run "$target" "rm -f '$REMOTE_ROOT/start.signal'"
    fi
    scp $SSH_OPTIONS "$ROOT_DIR/scripts/remote-agent.sh" "$target:$REMOTE_ROOT/remote-agent.sh"
    if [[ "$role" == "client" ]]; then
        scp $SSH_OPTIONS "$ROOT_DIR/client/build/libs/client.jar" "$target:$REMOTE_ROOT/client.jar"
        scp $SSH_OPTIONS "$config" "$target:$REMOTE_ROOT/client.cfg"
    else
        scp $SSH_OPTIONS "$ROOT_DIR/display/build/libs/display.jar" "$target:$REMOTE_ROOT/display.jar"
        scp $SSH_OPTIONS "$config" "$target:$REMOTE_ROOT/display.cfg"
    fi
}

echo "Staging client JARs to four hosts and display JARs to two stations..."
for host in "${client_hosts[@]}"; do
    stage_host "$host" client
done
for host in "${display_hosts[@]}"; do
    stage_host "$host" display
done

for index in "${!display_hosts[@]}"; do
    host="${display_hosts[$index]}"
    target="$(remote_target "$host")"
    display_id="occ-$((index + 1))"
    port=$((DISPLAY_CALLBACK_BASE_PORT + index))
    remote_targets+=("$target")
    remote_pidfiles+=("$REMOTE_ROOT/display-${display_id}.pid")
    remote_stop_commands+=("$REMOTE_ROOT/display.jar $display_id")
    ssh_run "$target" "bash '$REMOTE_ROOT/remote-agent.sh' start-display '$REMOTE_ROOT' '$display_id' '$port' '$OCC_DISPLAY_DISPLAY' '$OCC_DISPLAY_XAUTHORITY'"
done

for index in "${!display_hosts[@]}"; do
    host="${display_hosts[$index]}"
    target="$(remote_target "$host")"
    display_id="occ-$((index + 1))"
    ready=0
    for _ in $(seq 1 "$STARTUP_TIMEOUT_SECONDS"); do
        if ssh_run "$target" "bash '$REMOTE_ROOT/remote-agent.sh' ready-display '$REMOTE_ROOT' '$display_id'"; then
            ready=1
            break
        fi
        sleep 1
    done
    (( ready == 1 )) || fail "OCC display $display_id failed to start; inspect its remote log under $REMOTE_ROOT."
done

echo "Starting 24 bus simulators (six on each of four hosts)..."
client_index=0
for host_index in "${!client_hosts[@]}"; do
    host="${client_hosts[$host_index]}"
    target="$(remote_target "$host")"
    for slot in $(seq 1 "$BUSES_PER_HOST"); do
        client_index=$((client_index + 1))
        bus_id="bus-${client_index}"
        port=$((CLIENT_CALLBACK_BASE_PORT + host_index * BUSES_PER_HOST + slot - 1))
        remote_targets+=("$target")
        remote_pidfiles+=("$REMOTE_ROOT/client-${bus_id}.pid")
        remote_stop_commands+=("$REMOTE_ROOT/client.jar $bus_id")
        ssh_run "$target" "bash '$REMOTE_ROOT/remote-agent.sh' start-client '$REMOTE_ROOT' '$bus_id' '$port' '$IMAGE_COUNT' '$FREQUENCY_MS' '$CRITICAL_PERCENTAGE' '$RISK_PERCENTAGE'"
    done
done

echo "Waiting for all 24 clients to register..."
client_index=0
for host in "${client_hosts[@]}"; do
    target="$(remote_target "$host")"
    for _ in $(seq 1 "$BUSES_PER_HOST"); do
        client_index=$((client_index + 1))
        bus_id="bus-${client_index}"
        ready=0
        for _ in $(seq 1 "$STARTUP_TIMEOUT_SECONDS"); do
            if ssh_run "$target" "bash '$REMOTE_ROOT/remote-agent.sh' ready-client '$REMOTE_ROOT' '$bus_id'"; then
                ready=1
                break
            fi
            sleep 1
        done
        (( ready == 1 )) || fail "Client $bus_id failed to become ready; inspect its remote log under $REMOTE_ROOT."
    done
done

for host in "${client_hosts[@]}"; do
    target="$(remote_target "$host")"
    ssh_run "$target" "bash '$REMOTE_ROOT/remote-agent.sh' release-clients '$REMOTE_ROOT'"
done

echo "All clients are registered. Waiting for the configured image workload..."
client_index=0
for host in "${client_hosts[@]}"; do
    target="$(remote_target "$host")"
    for _ in $(seq 1 "$BUSES_PER_HOST"); do
        client_index=$((client_index + 1))
        bus_id="bus-${client_index}"
        complete=0
        for _ in $(seq 1 "$CLIENT_COMPLETION_TIMEOUT_SECONDS"); do
            if ssh_run "$target" "bash '$REMOTE_ROOT/remote-agent.sh' complete-client '$REMOTE_ROOT' '$bus_id'"; then
                complete=1
                break
            fi
            sleep 1
        done
        (( complete == 1 )) || fail "Client $bus_id did not complete; inspect its remote log under $REMOTE_ROOT."
    done
done

echo "24 clients completed. Both OCC displays remain subscribed."
echo "Server logs: $LOG_DIR"
echo "Archived images: $STORAGE_ROOT"
echo "Press Ctrl-C to stop remote processes and the local broker/server."
while true; do sleep 60; done
