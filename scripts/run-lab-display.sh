#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DISPLAY_ID="${1:-}"
DISPLAY_HOST="${2:-}"
SERVER_HOST="${3:-}"
DISPLAY_CALLBACK_PORT="${4:-}"
RUN_ID="${RUN_ID:-$(date +%Y%m%d-%H%M%S)-$$}"
LOG_DIR="${LOG_DIR:-$ROOT_DIR/experiments/lab-display-${DISPLAY_ID:-unknown}-$RUN_ID}"

fail() {
    echo "Error: $*" >&2
    exit 2
}

[[ "$DISPLAY_ID" =~ ^occ-[12]$ ]] || fail "Usage: $0 <occ-1|occ-2> <display-host-ip> <server-host-ip> [callback-port]"
[[ "$DISPLAY_HOST" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Provide this display machine's reachable IP/hostname."
[[ "$SERVER_HOST" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Provide the server's reachable IP/hostname."
if [[ -z "$DISPLAY_CALLBACK_PORT" ]]; then
    [[ "$DISPLAY_ID" == "occ-1" ]] && DISPLAY_CALLBACK_PORT=42000 || DISPLAY_CALLBACK_PORT=42001
fi
[[ "$DISPLAY_CALLBACK_PORT" =~ ^[1-9][0-9]*$ ]] \
    && (( DISPLAY_CALLBACK_PORT <= 65535 )) || fail "Invalid display callback port."

display_jar="$ROOT_DIR/display/build/libs/display.jar"
[[ -f "$display_jar" ]] || fail "Missing $display_jar; build on this machine first with ./gradlew build."
[[ -n "${DISPLAY:-}" ]] || fail "No DISPLAY is set. Run from the OCC operator's active graphical session."
mkdir -p "$LOG_DIR"
{
    echo "station=$DISPLAY_ID"
    echo "client_ip=$DISPLAY_HOST"
    echo "hostname=$(hostname -f 2>/dev/null || hostname)"
    echo "captured_at=$(date --iso-8601=seconds 2>/dev/null || date)"
    echo "logical_cpu_count=$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc)"
    lscpu 2>/dev/null | grep -E '^(Model name|CPU\(s\)|Thread|Core|Socket|NUMA node|Architecture):' || true
    free -b 2>/dev/null | awk '/^Mem:/ { print "memory_bytes="$2 }'
    echo "java_version:"
    java -version 2>&1
    echo "os=$(uname -a)"
} > "$LOG_DIR/display-host.txt"
display_config="$LOG_DIR/display.cfg"
printf 'BrokerRegistry.Proxy = BrokerRegistry: tcp -h %s -p 10000\nIce.Default.Host = %s\nIce.MessageSizeMax=10000\n' \
    "$SERVER_HOST" "$DISPLAY_HOST" > "$display_config"

cd "$LOG_DIR"
exec java -Ddisplay.require.graphical=true \
    -Ddisplay.callback.host="$DISPLAY_HOST" \
    -Ddisplay.callback.port="$DISPLAY_CALLBACK_PORT" \
    -jar "$display_jar" "$DISPLAY_ID"
