#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

usage() {
    cat <<'EOF'
Usage:
  scripts/run-distributed.sh server <server-host-ip>
  scripts/run-distributed.sh clients <host-group-1..6> <client-host-ip> <server-host-ip> [image-count] [frequency-ms] [critical-percent] [risk-percent]
  scripts/run-distributed.sh display <occ-1|occ-2> <display-host-ip> <server-host-ip> [callback-port]
  scripts/run-distributed.sh benchmark-clients <host-group-1..6> <client-host-ip> <server-host-ip> <shared-session-dir>
  scripts/run-distributed.sh benchmark-controller <server-host-ip> <shared-session-dir>

Run the selected command locally on its designated lab computer.
EOF
}

role="${1:-}"
shift || true
case "$role" in
    server)
        exec "$ROOT_DIR/scripts/run-lab-server.sh" "$@"
        ;;
    clients)
        exec "$ROOT_DIR/scripts/run-lab-clients.sh" "$@"
        ;;
    display)
        exec "$ROOT_DIR/scripts/run-lab-display.sh" "$@"
        ;;
    benchmark-clients)
        exec "$ROOT_DIR/scripts/run-lab-benchmark-worker.sh" "$@"
        ;;
    benchmark-controller)
        exec "$ROOT_DIR/scripts/run-lab-benchmark.sh" "$@"
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac
