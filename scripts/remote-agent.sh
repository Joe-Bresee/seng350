#!/usr/bin/env bash
set -euo pipefail

action="${1:?action required}"
run_dir="${2:?run directory required}"
mkdir -p "$run_dir"
cd "$run_dir"

case "$action" in
    start-client)
        bus_id="${3:?bus id required}"
        port="${4:?callback port required}"
        image_count="${5:?image count required}"
        frequency_ms="${6:?frequency required}"
        critical_percentage="${7:?critical percentage required}"
        risk_percentage="${8:?risk percentage required}"
        log_file="$run_dir/client-${bus_id}.log"
        pid_file="$run_dir/client-${bus_id}.pid"
        nohup java -Djava.awt.headless=true \
            -Dclient.callback.host="$(awk -F' = ' '$1 == "Ice.Default.Host" { print $2 }' "$run_dir/client.cfg")" \
            -Dclient.callback.port="$port" \
            -jar "$run_dir/client.jar" "$bus_id" "$image_count" "$frequency_ms" \
            "$critical_percentage" "" "$run_dir/start.signal" "$risk_percentage" \
            > "$log_file" 2>&1 < /dev/null &
        echo "$!" > "$pid_file"
        echo "Started client $bus_id (pid $(cat "$pid_file"))"
        ;;
    start-display)
        display_id="${3:?display id required}"
        port="${4:?callback port required}"
        display_value="${5:?DISPLAY value required}"
        xauthority="${6:-}"
        log_file="$run_dir/display-${display_id}.log"
        pid_file="$run_dir/display-${display_id}.pid"
        host="$(awk -F' = ' '$1 == "Ice.Default.Host" { print $2 }' "$run_dir/display.cfg")"
        if [[ -n "$xauthority" ]]; then
            nohup env DISPLAY="$display_value" XAUTHORITY="$xauthority" \
                java -Ddisplay.require.graphical=true \
                -Ddisplay.callback.host="$host" -Ddisplay.callback.port="$port" \
                -jar "$run_dir/display.jar" "$display_id" \
                > "$log_file" 2>&1 < /dev/null &
        else
            nohup env DISPLAY="$display_value" \
                java -Ddisplay.require.graphical=true \
                -Ddisplay.callback.host="$host" -Ddisplay.callback.port="$port" \
                -jar "$run_dir/display.jar" "$display_id" \
                > "$log_file" 2>&1 < /dev/null &
        fi
        echo "$!" > "$pid_file"
        echo "Started OCC display $display_id (pid $(cat "$pid_file"))"
        ;;
    ready-client)
        grep -Fq "Client ready: bus=${3:?bus id required}" \
            "$run_dir/client-${3}.log"
        ;;
    complete-client)
        grep -Fq "Client workload finished: bus=${3:?bus id required}" \
            "$run_dir/client-${3}.log"
        ;;
    ready-display)
        grep -Fq "OCC display ready: station=${3:?display id required}" \
            "$run_dir/display-${3}.log"
        ;;
    release-clients)
        touch "$run_dir/start.signal"
        ;;
    stop)
        pid_file="${3:?pid file required}"
        expected_command="${4:?expected process command required}"
        process_id="$(cat "$pid_file" 2>/dev/null || true)"
        if [[ "$process_id" =~ ^[1-9][0-9]*$ ]] && kill -0 "$process_id" 2>/dev/null; then
            command_line="$(ps -p "$process_id" -o args= || true)"
            if [[ "$command_line" == *"$expected_command"* ]]; then
                kill "$process_id"
            fi
        fi
        ;;
    *)
        echo "Unknown remote action: $action" >&2
        exit 2
        ;;
esac
