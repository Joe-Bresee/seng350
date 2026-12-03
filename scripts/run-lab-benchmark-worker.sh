#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST_GROUP="${1:-}"
CLIENT_HOST="${2:-}"
SERVER_HOST="${3:-}"
SESSION_DIR="${4:-}"
STARTUP_TIMEOUT_SECONDS="${STARTUP_TIMEOUT_SECONDS:-300}"
WORKER_WAIT_SECONDS="${WORKER_WAIT_SECONDS:-3600}"

fail() {
    echo "Error: $*" >&2
    exit 2
}

[[ "$HOST_GROUP" =~ ^[1-6]$ ]] || fail "Usage: $0 <host-group-1..6> <client-host-ip> <server-host-ip> <shared-session-dir>"
[[ "$CLIENT_HOST" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Provide this machine's reachable IP/hostname."
[[ "$SERVER_HOST" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Provide the server's reachable IP/hostname."
[[ "$SESSION_DIR" == /* ]] || fail "SESSION_DIR must be an absolute path shared identically by all lab computers."
[[ "$STARTUP_TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ && "$WORKER_WAIT_SECONDS" =~ ^[1-9][0-9]*$ ]] \
    || fail "Worker timeouts must be positive integers."

client_jar="$ROOT_DIR/client/build/libs/client.jar"
[[ -f "$client_jar" ]] || fail "Missing $client_jar; build the client JAR on this machine first."
[[ -d "$SESSION_DIR" ]] || fail "Shared session directory does not exist: $SESSION_DIR"
SESSION_DIR="$(cd "$SESSION_DIR" && pwd)"

group_dir="$SESSION_DIR/workers"
mkdir -p "$group_dir"
metadata="$group_dir/group-${HOST_GROUP}-host.txt"
{
    echo "group=$HOST_GROUP"
    echo "client_ip=$CLIENT_HOST"
    echo "hostname=$(hostname -f 2>/dev/null || hostname)"
    echo "captured_at=$(date --iso-8601=seconds 2>/dev/null || date)"
    echo "logical_cpu_count=$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc)"
    lscpu 2>/dev/null | grep -E '^(Model name|CPU\(s\)|Thread|Core|Socket|NUMA node|Architecture):' || true
    free -b 2>/dev/null | awk '/^Mem:/ { print "memory_bytes="$2 }'
    echo "java_version:"
    java -version 2>&1
    echo "os=$(uname -a)"
} > "$metadata"

wait_for_file() {
    local file="$1" timeout="$2" description="$3"
    local ticks=0 max_ticks=$((timeout * 10))
    while [[ ! -f "$file" ]]; do
        [[ ! -f "$SESSION_DIR/abort" ]] || fail "Benchmark aborted while waiting for $description."
        (( ticks < max_ticks )) || fail "Timed out waiting for $description: $file"
        sleep 0.1
        ((ticks += 1))
    done
}

client_pids=()
cleanup_clients() {
    local pid
    for pid in "${client_pids[@]}"; do
        if kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null || true
        fi
    done
    for pid in "${client_pids[@]}"; do
        wait "$pid" 2>/dev/null || true
    done
}
worker_exit() {
    local status=$?
    if (( status != 0 )); then
        touch "$SESSION_DIR/abort"
        cleanup_clients
    fi
}
trap worker_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

read_setting() {
    local key="$1"
    awk -F= -v key="$key" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' \
        "$SESSION_DIR/benchmark.conf"
}

wait_for_file "$SESSION_DIR/benchmark.conf" "$WORKER_WAIT_SECONDS" "benchmark configuration"
BUS_COUNTS="$(read_setting BUS_COUNTS)"
RUNS="$(read_setting RUNS)"
IMAGE_COUNT="$(read_setting IMAGE_COUNT)"
FREQUENCY_MS="$(read_setting FREQUENCY_MS)"
CRITICAL_PERCENTAGE="$(read_setting CRITICAL_PERCENTAGE)"
RISK_PERCENTAGE="$(read_setting RISK_PERCENTAGE)"
STARTUP_TIMEOUT_SECONDS="$(read_setting STARTUP_TIMEOUT_SECONDS)"
CLIENT_COMPLETION_TIMEOUT_SECONDS="$(read_setting CLIENT_COMPLETION_TIMEOUT_SECONDS)"
CLIENT_CALLBACK_BASE_PORT="$(read_setting CLIENT_CALLBACK_BASE_PORT)"
CALLBACK_PORTS_PER_HOST="$(read_setting CALLBACK_PORTS_PER_HOST)"
[[ -n "$BUS_COUNTS" && "$RUNS" =~ ^[1-9][0-9]*$ && "$IMAGE_COUNT" =~ ^[1-9][0-9]*$ ]] \
    || fail "Invalid benchmark configuration."
read -r -a bus_count_values <<< "$BUS_COUNTS"
[[ -n "$CLIENT_COMPLETION_TIMEOUT_SECONDS" && -n "$CALLBACK_PORTS_PER_HOST" ]] \
    || fail "Incomplete benchmark configuration."

touch "$group_dir/group-${HOST_GROUP}.ready"
client_config_dir="$group_dir/group-${HOST_GROUP}"
mkdir -p "$client_config_dir"
printf 'BrokerRegistry.Proxy = BrokerRegistry: tcp -h %s -p 10000\nIce.Default.Host = %s\nIce.MessageSizeMax=10000\n' \
    "$SERVER_HOST" "$CLIENT_HOST" > "$client_config_dir/client.cfg"

for bus_count in "${bus_count_values[@]}"; do
    for run in $(seq 1 "$RUNS"); do
        run_dir="$SESSION_DIR/runs/bus-${bus_count}-run-${run}"
        assignment="$run_dir/assignments/group-${HOST_GROUP}.txt"
        wait_for_file "$assignment" "$WORKER_WAIT_SECONDS" \
            "assignment for ${bus_count} buses, run ${run}"
        assigned_buses=()
        assigned_slots=()
        while IFS=$'\t' read -r bus_id slot; do
            [[ -n "$bus_id" ]] || continue
            assigned_buses+=("$bus_id")
            assigned_slots+=("$slot")
        done < "$assignment"
        client_pids=()
        bus_ids=()
        logs=()

        for index in "${!assigned_buses[@]}"; do
            bus_id="${assigned_buses[$index]}"
            slot="${assigned_slots[$index]}"
            [[ "$bus_id" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Invalid bus ID in assignment: $bus_id"
            callback_port=$((CLIENT_CALLBACK_BASE_PORT
                + (HOST_GROUP - 1) * CALLBACK_PORTS_PER_HOST + slot - 1))
            raw_file="$SESSION_DIR/raw/bus-${bus_count}-run-${run}/${bus_id}.csv"
            log_file="$SESSION_DIR/logs/bus-${bus_count}-run-${run}/${bus_id}.log"
            mkdir -p "$(dirname "$raw_file")" "$(dirname "$log_file")"
            bus_ids+=("$bus_id")
            logs+=("$log_file")
            (
                cd "$client_config_dir"
                exec java -Djava.awt.headless=true -Dbenchmark.quiet=true \
                    -Dclient.callback.host="$CLIENT_HOST" \
                    -Dclient.callback.port="$callback_port" \
                    -jar "$client_jar" "$bus_id" "$IMAGE_COUNT" "$FREQUENCY_MS" \
                    "$CRITICAL_PERCENTAGE" "$raw_file" "$run_dir/start.signal" \
                    "$RISK_PERCENTAGE" "$run_dir/complete.signal"
            ) > "$log_file" 2>&1 &
            client_pids+=("$!")
        done

        for index in "${!client_pids[@]}"; do
            pid="${client_pids[$index]}"
            ticks=0
            while ! grep -Fq "Client ready: bus=${bus_ids[$index]}" "${logs[$index]}"; do
                [[ ! -f "$SESSION_DIR/abort" ]] || fail "Benchmark aborted while clients were starting."
                kill -0 "$pid" 2>/dev/null || fail "Client ${bus_ids[$index]} exited during startup; see ${logs[$index]}."
                (( ticks < STARTUP_TIMEOUT_SECONDS * 10 )) || fail "Timed out waiting for ${bus_ids[$index]}."
                sleep 0.1
                ((ticks += 1))
            done
        done
        touch "$run_dir/ready/group-${HOST_GROUP}"

        wait_for_file "$run_dir/start.signal" "$WORKER_WAIT_SECONDS" \
            "start signal for ${bus_count} buses, run ${run}"
        for index in "${!client_pids[@]}"; do
            pid="${client_pids[$index]}"
            ticks=0
            while ! grep -Fq "Client workload finished: bus=${bus_ids[$index]}" "${logs[$index]}"; do
                [[ ! -f "$SESSION_DIR/abort" ]] || fail "Benchmark aborted during client workload."
                kill -0 "$pid" 2>/dev/null || fail "Client ${bus_ids[$index]} failed; see ${logs[$index]}."
                (( ticks < CLIENT_COMPLETION_TIMEOUT_SECONDS * 10 )) \
                    || fail "Timed out waiting for ${bus_ids[$index]} workload completion."
                sleep 0.1
                ((ticks += 1))
            done
        done
        touch "$run_dir/workload-finished/group-${HOST_GROUP}"
        wait_for_file "$run_dir/complete.signal" "$WORKER_WAIT_SECONDS" \
            "completion signal for ${bus_count} buses, run ${run}"

        status=0
        for index in "${!client_pids[@]}"; do
            wait "${client_pids[$index]}" || status=1
            if (( status != 0 )); then
                echo "Client ${bus_ids[$index]} exited unsuccessfully; see ${logs[$index]}" >&2
            fi
        done
        client_pids=()
        (( status == 0 )) || fail "A client failed in bus count ${bus_count}, run ${run}."
        touch "$run_dir/finished/group-${HOST_GROUP}"
    done
done

touch "$group_dir/group-${HOST_GROUP}.finished"
echo "Benchmark worker group $HOST_GROUP completed all assigned runs."
