#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DISPLAY_ID="${1:-}"
DISPLAY_HOST="${2:-}"
SERVER_HOST="${3:-}"
DISPLAY_CALLBACK_PORT="${4:-}"
source "$ROOT_DIR/scripts/lab-run-common.sh"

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
lab_init_run_context
LOG_DIR="${LOG_DIR:-$LAB_HOST_RUN_DIR/display-$DISPLAY_ID}"

display_jar="$ROOT_DIR/display/build/libs/display.jar"
[[ -f "$display_jar" ]] || fail "Missing $display_jar; build on this machine first with ./gradlew build."
[[ -n "${DISPLAY:-}" ]] || fail "No DISPLAY is set. Run from the OCC operator's active graphical session."
mkdir -p "$LOG_DIR"
display_config="$LOG_DIR/display.cfg"
printf 'BrokerRegistry.Proxy = BrokerRegistry: tcp -h %s -p 10000\nIce.Default.Host = %s\nIce.MessageSizeMax=10000\n' \
    "$SERVER_HOST" "$DISPLAY_HOST" > "$display_config"
lab_record_config "display" "$(cat <<EOF
Display ID: $DISPLAY_ID
Display address: $DISPLAY_HOST
Server address: $SERVER_HOST
Callback port: $DISPLAY_CALLBACK_PORT
Logs/configuration directory: $LOG_DIR
Display log: $LOG_DIR/display.log
Display config: BrokerRegistry.Proxy=tcp -h $SERVER_HOST -p 10000; Ice.Default.Host=$DISPLAY_HOST; Ice.MessageSizeMax=10000
EOF
)"

cd "$LOG_DIR"
exec java -Ddisplay.require.graphical=true \
    -Ddisplay.callback.host="$DISPLAY_HOST" \
    -Ddisplay.callback.port="$DISPLAY_CALLBACK_PORT" \
    -jar "$display_jar" "$DISPLAY_ID" >> "$LOG_DIR/display.log" 2>&1
