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
if (( $# > 0 )); then
    (( $# == 6 )) || fail "Provide either zero or six client hostnames."
    CLIENT_HOSTS=("$@")
fi
for host in "${CLIENT_HOSTS[@]}"; do
    [[ "$host" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Invalid client hostname: $host"
done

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
REPORT_DIR="$OUTPUT_DIR/report"
mkdir -p "$COLLECTED_DIR" "$REPORT_DIR"
rm -f "$RAW_OUTPUT" "$SUMMARY_OUTPUT"

raw_files=()
for group in {1..6}; do
    host="${CLIENT_HOSTS[$((group - 1))]}"
    for slot in {1..4}; do
        client_number=$(((group - 1) * 4 + slot))
        bus_id="lab-bus-$client_number"
        remote_file="$REMOTE_PROJECT_DIR/experiments/$RUN_ID/$host/clients-group-$group/raw-metrics/$bus_id.csv"
        local_file="$COLLECTED_DIR/$bus_id.csv"
        echo "Collecting $bus_id from $host"
        if ! scp -q "$host:$remote_file" "$local_file"; then
            fail "Could not collect $remote_file (check RUN_ID, remote project path, and SSH access)."
        fi
        raw_files+=("$local_file")
    done
done

{
    printf 'host_group,client_host,client_count,first_bus_id,last_bus_id\n'
    for group in {1..6}; do
        first_bus=$(((group - 1) * 4 + 1))
        last_bus=$((first_bus + 3))
        printf '%s,%s,4,lab-bus-%s,lab-bus-%s\n' \
            "$group" "${CLIENT_HOSTS[$((group - 1))]}" "$first_bus" "$last_bus"
    done
} > "$ALLOCATION_OUTPUT"

python3 "$ROOT_DIR/scripts/aggregate-benchmark.py" \
    --bus-count 24 \
    --run "$RUN_ID" \
    --image-count "$IMAGE_COUNT" \
    --duration-seconds "$DURATION_SECONDS" \
    --raw-output "$RAW_OUTPUT" \
    --summary-output "$SUMMARY_OUTPUT" \
    "${raw_files[@]}"

python3 "$ROOT_DIR/scripts/generate-lab-benchmark-report.py" \
    --raw "$RAW_OUTPUT" \
    --summary "$SUMMARY_OUTPUT" \
    --allocation "$ALLOCATION_OUTPUT" \
    --out-dir "$REPORT_DIR"

echo "Collected and aggregated 24 client CSVs."
echo "Raw messages: $RAW_OUTPUT"
echo "Run summary: $SUMMARY_OUTPUT"
echo "Host allocation: $ALLOCATION_OUTPUT"
echo "Report artifacts: $REPORT_DIR"
