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

## Distributed lab deployment (manual per computer)

Run the role-specific command directly on each lab computer. No SSH
orchestration is used. Clone/copy this repository to each machine and build it
there so each role has its required JAR:

```bash
./gradlew clean build
```

Use Ubuntu/Linux with Java 17 and the ZeroC Ice Slice compiler installed. Make
sure the server computer's reachable IP can be contacted from all client and
display computers. Open TCP `10000` (broker) and `8000` (server) on the server,
TCP `41000-41023` inbound on the six client computers, and TCP `42000-42001`
inbound on the display computer. Callback ports are assigned uniquely across
the 24 buses and two displays. Use each computer's actual reachable lab IP,
not `localhost`.

### 1. Start broker and OCC server

On the server computer, leave this running in a terminal:

```bash
LOG_DIR=experiments/lab-demo-1/server \
STORAGE_ROOT=storage/lab-demo-1 \
bash scripts/run-distributed.sh server 142.104.81.12
```

Replace `142.104.81.12` if the server has a different reachable address. Broker and
server logs and archived images are stored in run-specific directories under
`experiments/` and `storage/`. Press Ctrl-C in this terminal to stop both
services after the demonstration.

### 2. Start the two OCC operator displays

Run one command in a terminal on each display computer, from its active
graphical desktop session:

```bash
LOG_DIR=experiments/lab-demo-1/occ-1 \
bash scripts/run-distributed.sh display occ-1 142.104.81.11 142.104.81.12
LOG_DIR=experiments/lab-demo-1/occ-2 \
bash scripts/run-distributed.sh display occ-2 142.104.81.11 142.104.81.12
```

Both display processes run on `142.104.81.11`; the default callback ports are
`42000` for `occ-1` and `42001` for `occ-2`. The Java Swing alert windows run
locally on that computer's active desktop session; keep both processes running
to receive alerts.

### 3. Start four bus simulators on each of six client computers

On each client computer, run the script with its host-group number, that
computer's reachable IP, and the server IP:

```bash
LOG_DIR=experiments/lab-demo-1/clients-10 bash scripts/run-distributed.sh clients 1 142.104.81.10 142.104.81.12
LOG_DIR=experiments/lab-demo-1/clients-9  bash scripts/run-distributed.sh clients 2 142.104.81.9  142.104.81.12
LOG_DIR=experiments/lab-demo-1/clients-8  bash scripts/run-distributed.sh clients 3 142.104.81.8  142.104.81.12
LOG_DIR=experiments/lab-demo-1/clients-7  bash scripts/run-distributed.sh clients 4 142.104.81.7  142.104.81.12
LOG_DIR=experiments/lab-demo-1/clients-6  bash scripts/run-distributed.sh clients 5 142.104.81.6  142.104.81.12
LOG_DIR=experiments/lab-demo-1/clients-5  bash scripts/run-distributed.sh clients 6 142.104.81.5  142.104.81.12
```

Each command starts four concurrent simulators and waits until they finish.
The six host groups use unique IDs `lab-bus-1` through `lab-bus-24`; callback
ports are `41000-41003`, `41004-41007`, `41008-41011`, `41012-41015`,
`41016-41019`, and `41020-41023`, respectively. Optional arguments after the
server IP are image count,
frequency in milliseconds, critical percentage, and risk percentage. For
example:

```bash
bash scripts/run-distributed.sh clients 1 142.104.81.10 142.104.81.12 200 100 50 10
```

Each command writes its four client logs to a unique folder under
`experiments/`. Run display commands before client commands so both display
stations are registered before alert broadcasts begin. `scripts/run-lab-server.sh`,
`scripts/run-lab-clients.sh`, and `scripts/run-lab-display.sh` can also be run
directly with the same arguments; `run-distributed.sh` is a short role
dispatcher.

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

## Concurrent benchmark

Build first, then run the scale harness:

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
and mean/p95/population standard deviation for latency and jitter (including
critical and risk latency breakdowns). The aggregate CSV path is
`AGGREGATE_CSV`. Client and service logs are retained under
`experiments/benchmark-logs/`.

The thread-pool experiment harness remains available:

```bash
./scripts/run-experiments.sh
```
