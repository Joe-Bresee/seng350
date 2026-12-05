#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DISPLAY_ID="$1"
DISPLAY_HOST="$2"
SERVER_HOST="$3"
source "$ROOT_DIR/scripts/lab-run-common.sh"

[[ "$DISPLAY_ID" == "occ-1" ]] && DISPLAY_CALLBACK_PORT=42000 || DISPLAY_CALLBACK_PORT=42001
lab_init_run_context
LOG_DIR="${LOG_DIR:-$LAB_HOST_RUN_DIR/display-$DISPLAY_ID}"

display_jar="$ROOT_DIR/display/build/libs/display.jar"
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
