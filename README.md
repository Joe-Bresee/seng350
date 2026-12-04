# SENG 350 Distributed Observer with Ice

This project uses ZeroC Ice Slice contracts for image submissions, observer
notifications, MVC subject operations, and a broker service registry.

## Build

```bash
./gradlew clean build
```

## Start the services

Start the broker and central server together:

```bash
./scripts/run-server.sh
```

Clients resolve the `central` server through the broker at port `10000`; they
do not configure the server endpoint. The server registers its proxy at startup
and unregisters it at shutdown. Clients register their callback when they
subscribe and unregister it when they exit. The broker also removes callback
registrations that become unreachable.

For multi-host deployments, point `BrokerRegistry.Proxy` in `client.cfg` and
the server configuration to the reachable broker host. Set `Ice.Default.Host`
on the server to its reachable address (so the registered service proxy is
routable), and set it on each client to that client's reachable callback
address.

## Distributed lab deployment (SSH and synchronized tmux panes)

The lab machines are named `elw-b238-02` through `elw-b238-09`: clients are
machines 2-7, the OCC display is machine 8, and the server is machine 9. Clone
or copy this repository to all eight machines and build it on each one so its
required JARs are present:

```bash
./gradlew clean build
```

Use Ubuntu/Linux with Java 17 and the ZeroC Ice Slice compiler installed.
Ensure the hostnames resolve between lab machines and allow TCP `10000` and
`8000` on the server, `41000-41023` on the clients, and `42000-42001` on the
OCC machine. The scripts use the lab hostnames as the Ice callback and server
addresses.

Choose one `RUN_ID` for the whole distributed test and pass the same value to
every lab script on every machine (for example, replace `20261204-150000`
below with the run's date and time). If omitted, each script creates a local
timestamp-based run ID, so separately started machines will not be grouped.
Each run is stored in `experiments/<RUN_ID>/<hostname>/`; its
`test-configurations.txt` manifest records the effective settings from each
role as the scripts start. Unless the project directory is on shared storage,
each host has its own copy of this run directory and manifest; matching
`RUN_ID`s do not automatically copy or combine files between machines. Use the
distributed collector below to retrieve the client metrics after the run.

### 1. Start the server on machine 9

In a terminal, SSH to the server, change to the project directory, and leave
the server command running:

```bash
ssh elw-b238-09
cd /path/to/seng350
RUN_ID=20261204-150000 bash scripts/run-lab-server.sh elw-b238-09
```

Broker/server logs and archived images are stored automatically in
`experiments/<RUN_ID>/elw-b238-09/server/` and
`storage/lab/<RUN_ID>/elw-b238-09/server/`. Press Ctrl-C in this terminal to
stop both services.

### 2. Start both OCC displays on machine 8

From two terminals in the active graphical desktop session, SSH to the OCC
machine and start one display process in each terminal:

```bash
ssh elw-b238-08
cd /path/to/seng350
RUN_ID=20261204-150000 bash scripts/run-lab-display.sh occ-1 elw-b238-08 elw-b238-09
```

```bash
ssh elw-b238-08
cd /path/to/seng350
RUN_ID=20261204-150000 bash scripts/run-lab-display.sh occ-2 elw-b238-08 elw-b238-09
```

The displays use callback ports `42000` (`occ-1`) and `42001` (`occ-2`). Keep
both processes running to receive alerts. Each process creates its own folder
beneath `experiments/<RUN_ID>/<hostname>/`, so hosts and display instances do
not write into the same folder.
The display requires an active graphical `DISPLAY`. A plain SSH session may
not provide one; use terminals on the OCC desktop, or configure SSH X11
forwarding and an X server on the computer where you want the windows shown.

### 3. Start all six client hosts together with tmux

From your local terminal (not inside SSH), paste this block to create a tmux
session with six panes and connect each pane to a client:

```bash
tmux new-session -d -s lab-clients
tmux split-window -t lab-clients:0
tmux split-window -t lab-clients:0
tmux split-window -t lab-clients:0
tmux split-window -t lab-clients:0
tmux split-window -t lab-clients:0
tmux select-layout -t lab-clients:0 tiled
tmux send-keys -t lab-clients:0.0 'ssh elw-b238-07' C-m
tmux send-keys -t lab-clients:0.1 'ssh elw-b238-06' C-m
tmux send-keys -t lab-clients:0.2 'ssh elw-b238-05' C-m
tmux send-keys -t lab-clients:0.3 'ssh elw-b238-04' C-m
tmux send-keys -t lab-clients:0.4 'ssh elw-b238-03' C-m
tmux send-keys -t lab-clients:0.5 'ssh elw-b238-02' C-m
tmux attach-session -t lab-clients
```

If prompted, complete SSH authentication in each pane. When all six panes show
their remote shell, enable synchronized typing: press `Ctrl-b`, release it,
press `:` and enter:

```text
setw synchronize-panes on
```

Press Enter. Now commands and text you type go to all six panes. Change to the
project directory on every remote machine (replace the path with where you
cloned this project):

```bash
cd /path/to/seng350
```

Then type and submit the client command once. Hostname detection picks the
right group (machine 7 is group 1 through machine 2 as group 6):

```bash
RUN_ID=20261204-150000 bash scripts/run-lab-clients.sh auto elw-b238-09 100 200 50 10
```

As soon as the command starts in all six panes, turn synchronized typing off:
press `Ctrl-b`, release it, press `:`, enter the following, and press Enter:

```text
setw synchronize-panes off
```

The options are server hostname, image count, frequency in milliseconds,
critical-event percentage, and risk-event percentage. All six hosts use those
same workload settings. Each host starts four concurrent instances, for 24
total, with unique IDs `lab-bus-1` through `lab-bus-24` and callback ports
`41000-41023`. The six commands run independently and wait for their own four
clients to finish. Start the server and both OCC displays before launching
the client command so the service and alert observers are ready. When finished,
leave tmux with `Ctrl-b` then `d` (detach); reconnect later with
`tmux attach-session -t lab-clients`.

Each client also writes a per-message metrics CSV under
`experiments/<RUN_ID>/<hostname>/clients-group-<group>/raw-metrics/`. After all
six client commands finish, collect and aggregate the 24 CSVs from a machine
with SSH/SCP access to the client hosts. Supply the measured fleet-wide test
duration (from the first client workload starting until the last one finishes):

```bash
RUN_ID=20261204-150000
IMAGE_COUNT=100 bash scripts/collect-lab-benchmark.sh "$RUN_ID" 24.7
```

The collector uses the six documented client hostnames by default. Set
`REMOTE_PROJECT_DIR` if the project is checked out at a different absolute path
on the remote hosts; set `IMAGE_COUNT` if the clients sent a different number
of images. Alternatively, pass six client hostnames after the duration. The
collector downloads all 24 per-client metric CSVs, validates the new CSV
columns and sample counts, and writes combined raw data, aggregate metrics,
host allocation, and report artifacts under
`experiments/<RUN_ID>/aggregate/`. Preserve the original per-host logs and CSVs
as benchmark evidence as well.

### Run manually configured client workloads

To use different workload options on individual hosts, turn synchronized panes
off and run the command separately in each SSH pane. In this explicit form the
arguments are host-group, client-hostname, server-hostname, image count,
frequency in milliseconds, critical percentage, and risk percentage. For
example:

```bash
bash scripts/run-lab-clients.sh 1 elw-b238-07 elw-b238-09 200 100 50 10
```

The four instances on a host share the options supplied to that command.

Run four sample clients in another terminal:

```bash
./scripts/run-clients.sh 100 0 50
```

The arguments are image count, interval in milliseconds, critical-event
percentage, and optional risk-event percentage. Remaining images are sent as
`GENERALINTEREST`; critical images produce targeted `ACTION for <busId>`
notifications, and risk images produce targeted `RISK for <busId>` notifications.
General-interest notifications are broadcast to all active client observers.

Run the three-client performance experiment (builds the project, starts the
broker/server, and prints each client's result):

```bash
./script.sh
```

Set `BUS_COUNT`, `IMAGE_COUNT`, `FREQUENCY_MS`, `CRITICAL_PERCENTAGE`, and
`RISK_PERCENTAGE` to adjust its workload. All clients subscribe before the
shared start signal and remain subscribed until every client completes, so
broadcast delivery is measured against the full active bus set. Logs and
archived images are written to unique paths under `experiments/` and `storage/`.

## Image archive

The server creates `./storage/<busId>/` as needed and writes each incoming
image using its event tag and timestamp. Timestamp collisions receive a
numeric suffix. The storage root can be overridden with the Java system
property `storage.root`.

## Concurrent benchmark (single-machine utility)

This optional harness is separate from the eight-machine lab startup
instructions above. It launches and synchronizes clients on the same machine
for controlled performance runs; it does not coordinate the lab computers.
Build first, then run it locally:

```bash
./scripts/run-benchmark.sh
```

By default it runs 10, 50, and 100 concurrent buses, each sending 100 images.
All clients synchronize at a start barrier and remain registered through the
whole run. Configure the workload and output paths with environment variables:

```bash
BUS_COUNTS="10 50 100" RUNS=3 IMAGE_COUNT=200 \
  CRITICAL_PERCENTAGE=50 RISK_PERCENTAGE=10 \
  OUTPUT_CSV=experiments/benchmark.csv \
  AGGREGATE_CSV=experiments/benchmark-summary.csv \
  ./scripts/run-benchmark.sh
```

The raw per-client CSV files contain one row per attempted image, including the
bus, sequence, event tag, send-to-acknowledgement latency, absolute latency
jitter from the preceding request, archive result, and expected/delivered
notification counts. This consolidated raw CSV is the `OUTPUT_CSV`; the
per-client source CSVs are retained in `RAW_DIR`. Acknowledgement latency uses
a monotonic client timer and includes server archiving plus synchronous
observer acknowledgements. The aggregate CSV contains one row per scale/run
with archive and notification success rates, general-interest broadcast
delivery ratio, aggregate archived throughput over the measured run duration,
and mean/p95/population standard deviation for acknowledgement latency
(including critical and risk latency breakdowns). Mean and p95 `jitter_ms`
represent the absolute change from the preceding acknowledgement latency;
`latency_stddev_ms` is the population standard deviation of acknowledgement
latency, matching the report's jitter measure. The aggregate CSV path is
`AGGREGATE_CSV`. Client and service logs, raw metrics, and aggregate CSV output
are stored in an automatically generated, hostname- and timestamp-specific
folder under `experiments/benchmark/`.

The thread-pool experiment harness remains available:

```bash
./scripts/run-experiments.sh
```
