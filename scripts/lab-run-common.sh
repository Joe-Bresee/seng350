#!/usr/bin/env bash

lab_init_run_context() {
    LAB_RUN_ID="${RUN_ID:-$(date +%Y%m%d-%H%M%S)}"
    if [[ ! "$LAB_RUN_ID" =~ ^[A-Za-z0-9._-]+$ ]]; then
        echo "RUN_ID may contain only letters, numbers, dots, underscores, and hyphens." >&2
        return 2
    fi

    LAB_HOST_NAME="$(hostname -s | tr -cd 'A-Za-z0-9._-')"
    LAB_RUN_DIR="${RUN_DIR:-$ROOT_DIR/experiments/$LAB_RUN_ID}"
    LAB_HOST_RUN_DIR="$LAB_RUN_DIR/$LAB_HOST_NAME"
    LAB_RUN_CONFIG="${RUN_CONFIG:-$LAB_RUN_DIR/test-configurations.txt}"

    lab_record_host_metadata
}

lab_record_host_metadata() {
    local metadata_file="$LAB_HOST_RUN_DIR/host-metadata.csv"
    local lock_file="$LAB_HOST_RUN_DIR/host-metadata.lock"
    local logical_cpu_count available_cpu_count physical_core_count

    logical_cpu_count="$(getconf _NPROCESSORS_ONLN 2>/dev/null || true)"
    available_cpu_count="$(nproc 2>/dev/null || true)"
    physical_core_count="$(lscpu -p=SOCKET,CORE 2>/dev/null | awk -F, '$1 !~ /^#/ { cores[$1 ":" $2] = 1 } END { if (length(cores)) print length(cores) }')"

    [[ "$logical_cpu_count" =~ ^[1-9][0-9]*$ ]] || logical_cpu_count="unknown"
    [[ "$available_cpu_count" =~ ^[1-9][0-9]*$ ]] || available_cpu_count="$logical_cpu_count"
    [[ "$physical_core_count" =~ ^[1-9][0-9]*$ ]] || physical_core_count="unknown"

    mkdir -p "$LAB_HOST_RUN_DIR"
    {
        flock -x 9
        if [[ ! -s "$metadata_file" ]]; then
            printf 'hostname,physical_core_count,online_logical_cpu_count,available_logical_cpu_count\n%s,%s,%s,%s\n' \
                "$LAB_HOST_NAME" "$physical_core_count" "$logical_cpu_count" "$available_cpu_count" > "$metadata_file"
        fi
    } 9>"$lock_file"
}

lab_record_config() {
    local role="$1"
    local details="$2"

    mkdir -p "$(dirname "$LAB_RUN_CONFIG")"
    {
        flock -x 9
        printf '============================================================\nRole: %s\nRun ID: %s\nHostname: %s\n%s\n\n' \
            "$role" "$LAB_RUN_ID" "$LAB_HOST_NAME" "$details" >&9
    } 9>>"$LAB_RUN_CONFIG"
}