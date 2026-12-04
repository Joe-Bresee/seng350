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