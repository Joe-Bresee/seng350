#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN_ID="${1:-}"
DURATION_SECONDS="${2:-}"
shift $(( $# >= 2 ? 2 : $# ))

fail() {
    echo "Error: $*" >&2
    echo "Usage: $0 <run-id> <fleet-duration-seconds> [client-host-1 ... client-host-6]" >&2
    exit 2
}

[[ "$RUN_ID" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Provide a valid RUN_ID."
[[ "$DURATION_SECONDS" =~ ^[0-9]+([.][0-9]+)?$ ]] || fail "Duration must be a positive number of seconds."
python3 - "$DURATION_SECONDS" <<'PY' || fail "Duration must be a positive finite number of seconds."
import math
import sys
value = float(sys.argv[1])
raise SystemExit(0 if math.isfinite(value) and value > 0 else 1)
PY

CLIENT_HOSTS=(elw-b238-07 elw-b238-06 elw-b238-05 elw-b238-04 elw-b238-03 elw-b238-02)
SERVER_MACHINE="${SERVER_MACHINE:-elw-b238-09}"
DISPLAY_MACHINE="${DISPLAY_MACHINE:-elw-b238-08}"
if (( $# > 0 )); then
    (( $# == 6 )) || fail "Provide either zero or six client hostnames."
    CLIENT_HOSTS=("$@")
fi
for host in "${CLIENT_HOSTS[@]}"; do
    [[ "$host" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Invalid client hostname: $host"
done
[[ "$SERVER_MACHINE" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Invalid server machine hostname: $SERVER_MACHINE"
[[ "$DISPLAY_MACHINE" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Invalid display machine hostname: $DISPLAY_MACHINE"

TOTAL_BUS="${TOTAL_BUS:-}"
BUS_COUNTS="${BUS_COUNTS:-}"
if [[ -n "$TOTAL_BUS" && -n "$BUS_COUNTS" ]]; then
    fail "Set either TOTAL_BUS or BUS_COUNTS, not both."
fi
if [[ -n "$TOTAL_BUS" ]]; then
    [[ "$TOTAL_BUS" =~ ^[1-9][0-9]*$ ]] || fail "TOTAL_BUS must be a positive integer."
    (( TOTAL_BUS <= 600 )) || fail "TOTAL_BUS cannot exceed 600."
    per_group=$((TOTAL_BUS / 6))
    remainder=$((TOTAL_BUS % 6))
    BUS_COUNTS=""
    for group in {1..6}; do
        count="$per_group"
        (( group <= remainder )) && ((count += 1))
        BUS_COUNTS+="${BUS_COUNTS:+,}$count"
    done
elif [[ -z "$BUS_COUNTS" ]]; then
    BUS_COUNTS="4,4,4,4,4,4"
fi
IFS=',' read -r -a GROUP_BUS_COUNTS <<< "$BUS_COUNTS"
(( ${#GROUP_BUS_COUNTS[@]} == 6 )) || fail "BUS_COUNTS must contain six comma-separated counts in host-group order."
EXPECTED_BUS_COUNT=0
for count in "${GROUP_BUS_COUNTS[@]}"; do
    [[ "$count" =~ ^(0|[1-9][0-9]*)$ ]] || fail "BUS_COUNTS entries must be non-negative integers."
    (( count <= 100 )) || fail "BUS_COUNTS entries cannot exceed 100."
    EXPECTED_BUS_COUNT=$((EXPECTED_BUS_COUNT + count))
done
(( EXPECTED_BUS_COUNT > 0 )) || fail "At least one client must be expected."
if [[ -n "$TOTAL_BUS" && "$EXPECTED_BUS_COUNT" != "$TOTAL_BUS" ]]; then
    fail "Internal TOTAL_BUS allocation mismatch."
fi

IMAGE_COUNT="${IMAGE_COUNT:-100}"
[[ "$IMAGE_COUNT" =~ ^[1-9][0-9]*$ ]] || fail "IMAGE_COUNT must be a positive integer."
REMOTE_PROJECT_DIR="${REMOTE_PROJECT_DIR:-$ROOT_DIR}"
[[ "$REMOTE_PROJECT_DIR" == /* && "$REMOTE_PROJECT_DIR" != *[[:space:]]* ]] \
    || fail "REMOTE_PROJECT_DIR must be an absolute path without whitespace."
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT_DIR/experiments/$RUN_ID/aggregate}"
if [[ "$OUTPUT_DIR" != /* ]]; then
    OUTPUT_DIR="$ROOT_DIR/$OUTPUT_DIR"
fi

COLLECTED_DIR="$OUTPUT_DIR/collected-raw"
RAW_OUTPUT="$OUTPUT_DIR/raw-messages.csv"
SUMMARY_OUTPUT="$OUTPUT_DIR/run-summary.csv"
ALLOCATION_OUTPUT="$OUTPUT_DIR/host-allocation.csv"
HOST_ENVIRONMENT_OUTPUT="$OUTPUT_DIR/host-environment.csv"
COLLECTED_HOST_METADATA_DIR="$OUTPUT_DIR/collected-host-metadata"
REPORT_DIR="$OUTPUT_DIR/report"
mkdir -p "$COLLECTED_DIR" "$COLLECTED_HOST_METADATA_DIR" "$REPORT_DIR"
rm -f "$RAW_OUTPUT" "$SUMMARY_OUTPUT"

raw_files=()
notification_summary_args=()
for group in {1..6}; do
    host="${CLIENT_HOSTS[$((group - 1))]}"
    group_bus_count="${GROUP_BUS_COUNTS[$((group - 1))]}"
    for ((slot = 1; slot <= group_bus_count; slot++)); do
        bus_id="lab-bus-g${group}-${slot}"
        remote_file="$REMOTE_PROJECT_DIR/experiments/$RUN_ID/$host/clients-group-$group/raw-metrics/$bus_id.csv"
        local_file="$COLLECTED_DIR/$bus_id.csv"
        echo "Collecting $bus_id from $host"
        if ! scp -q "$host:$remote_file" "$local_file"; then
            fail "Could not collect $remote_file (check RUN_ID, remote project path, and SSH access)."
        fi
        raw_files+=("$local_file")

        remote_summary="$REMOTE_PROJECT_DIR/experiments/$RUN_ID/$host/clients-group-$group/raw-metrics/$bus_id-notifications.csv"
        local_summary="$COLLECTED_DIR/$bus_id-notifications.csv"
        echo "Collecting callback receipt counts for $bus_id from $host"
        if ! scp -q "$host:$remote_summary" "$local_summary"; then
            fail "Could not collect $remote_summary (ensure the client completed the asynchronous-notification drain)."
        fi
        notification_summary_args+=(--notification-summary "$local_summary")
    done
done

{
    printf 'role,hostname,physical_core_count,online_logical_cpu_count,available_logical_cpu_count\n'
    for role_host in "server:$SERVER_MACHINE" "display:$DISPLAY_MACHINE"; do
        role="${role_host%%:*}"
        host="${role_host#*:}"
        remote_file="$REMOTE_PROJECT_DIR/experiments/$RUN_ID/$host/host-metadata.csv"
        local_file="$COLLECTED_HOST_METADATA_DIR/$role-$host.csv"
        echo "Collecting $role CPU metadata from $host" >&2
        if ! scp -q "$host:$remote_file" "$local_file"; then
            fail "Could not collect $remote_file (ensure the role launcher used this RUN_ID and host checkout)."
        fi
        IFS=, read -r metadata_hostname physical_cores online_logical available_logical < <(tail -n 1 "$local_file")
        [[ "$metadata_hostname" == "$host" ]] || fail "Host metadata hostname mismatch in $local_file."
        printf '%s,%s,%s,%s,%s\n' "$role" "$metadata_hostname" "$physical_cores" "$online_logical" "$available_logical"
    done
    for group in {1..6}; do
        host="${CLIENT_HOSTS[$((group - 1))]}"
        remote_file="$REMOTE_PROJECT_DIR/experiments/$RUN_ID/$host/host-metadata.csv"
        local_file="$COLLECTED_HOST_METADATA_DIR/client-group-$group-$host.csv"
        echo "Collecting client CPU metadata from $host" >&2
        if ! scp -q "$host:$remote_file" "$local_file"; then
            fail "Could not collect $remote_file (ensure each client host launcher used this RUN_ID and host checkout)."
        fi
        IFS=, read -r metadata_hostname physical_cores online_logical available_logical < <(tail -n 1 "$local_file")
        [[ "$metadata_hostname" == "$host" ]] || fail "Host metadata hostname mismatch in $local_file."
        printf 'client-group-%s,%s,%s,%s,%s\n' "$group" "$metadata_hostname" "$physical_cores" "$online_logical" "$available_logical"
    done
} > "$HOST_ENVIRONMENT_OUTPUT"

{
    printf 'host_group,client_host,client_count,first_bus_id,last_bus_id\n'
    for group in {1..6}; do
        group_bus_count="${GROUP_BUS_COUNTS[$((group - 1))]}"
        if (( group_bus_count == 0 )); then
            printf '%s,%s,0,,\n' "$group" "${CLIENT_HOSTS[$((group - 1))]}"
        else
            printf '%s,%s,%s,lab-bus-g%s-1,lab-bus-g%s-%s\n' \
                "$group" "${CLIENT_HOSTS[$((group - 1))]}" "$group_bus_count" \
                "$group" "$group" "$group_bus_count"
        fi
    done
} > "$ALLOCATION_OUTPUT"

python3 "$ROOT_DIR/scripts/aggregate-benchmark.py" \
    --bus-count "$EXPECTED_BUS_COUNT" \
    --run "$RUN_ID" \
    --image-count "$IMAGE_COUNT" \
    --duration-seconds "$DURATION_SECONDS" \
    --raw-output "$RAW_OUTPUT" \
    --summary-output "$SUMMARY_OUTPUT" \
    "${notification_summary_args[@]}" \
    "${raw_files[@]}"

python3 "$ROOT_DIR/scripts/generate-lab-benchmark-report.py" \
    --raw "$RAW_OUTPUT" \
    --summary "$SUMMARY_OUTPUT" \
    --allocation "$ALLOCATION_OUTPUT" \
    --out-dir "$REPORT_DIR"

echo "Collected and aggregated $EXPECTED_BUS_COUNT client CSVs (per host: ${GROUP_BUS_COUNTS[*]})."
echo "Raw messages: $RAW_OUTPUT"
echo "Run summary: $SUMMARY_OUTPUT"
echo "Host allocation: $ALLOCATION_OUTPUT"
echo "Host CPU metadata: $HOST_ENVIRONMENT_OUTPUT"
echo "Report artifacts: $REPORT_DIR"
