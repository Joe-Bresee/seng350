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

## Distributed lab deployment

The distributed launcher starts the broker and OCC server on the computer where
you run it, copies the client/display JARs to remote Linux hosts over SSH, starts
six bus simulators on each of four client hosts, and starts two OCC alert display
stations. It assumes the project has already been built on the server computer:

```bash
./gradlew clean build
```

Before launching:

* The server computer must be reachable at its lab-network address, with TCP
  ports `10000` (broker registry) and `8000` (server) reachable by the clients
  and display hosts. Allow SSH (usually TCP `22`) from the launcher to every
  remote host. The default callback ranges are `41000-41023` on the four client
  hosts and `42000-42001` on the display hosts; change the callback base-port
  variables below and allow the corresponding ranges if necessary.
* The four client hosts and two display hosts must run Linux with Java 17 or
  compatible, accept non-interactive SSH from the server computer, and have
  `scp`/`bash`. Set up SSH keys and host-key verification before the demo; the
  launcher does not copy secrets or bypass SSH host-key checks.
* The OCC display hosts need an active graphical desktop session. The default
  `OCC_DISPLAY_DISPLAY=:0` assumes the operators are logged into display `:0`.
  SSH must use the same account as that desktop session, or be given access to
  its X server. If needed, set `OCC_DISPLAY_XAUTHORITY` to that desktop
  session's absolute Xauthority file path. The launcher reports display
  startup failures; check the remote display logs if no window appears.
* Configure the lab firewall so clients and display stations can connect to
  the server and broker, and so the server can connect back to each advertised
  client/display host and callback port. The callback ports are fixed per
  process to make firewall rules practical. Use unique IPs/hostnames and ensure
  each host's address is reachable from the server.

Run this command on the server computer, replacing the example addresses:

```bash
SERVER_HOST=10.0.0.10 \
CLIENT_HOSTS="10.0.0.21 10.0.0.22 10.0.0.23 10.0.0.24" \
OCC_DISPLAY_HOSTS="10.0.0.31 10.0.0.32" \
SSH_USER=student \
IMAGE_COUNT=100 FREQUENCY_MS=200 \
bash scripts/run-distributed.sh
```

The default workload starts 24 unique bus IDs (`bus-1` through `bus-24`), six
per client host. It starts the two displays as `occ-1` and `occ-2`. The script
does not rebuild the project. It stages JARs and generated per-host Ice configs
under `/tmp/seng350-<run-id>` on remote machines. Client and display logs remain
there; server logs and archived images remain under the local `experiments/`
and `storage/` run directories printed at startup. Press Ctrl-C in the
launcher terminal to stop the started remote processes and local services.

Useful overrides include `BUSES_PER_HOST` (currently required to be six),
`CLIENT_CALLBACK_BASE_PORT`, `DISPLAY_CALLBACK_BASE_PORT`,
`OCC_DISPLAY_DISPLAY`, `OCC_DISPLAY_XAUTHORITY`, `STARTUP_TIMEOUT_SECONDS`,
`CLIENT_COMPLETION_TIMEOUT_SECONDS`, `LOG_DIR`, `STORAGE_ROOT`, and
`REMOTE_ROOT`. Each client advertises its host and assigned callback port in
its Ice proxy; no client uses `localhost` for callbacks in this deployment.
The two display processes register dynamically with the broker and receive
alert events from the OCC server while they are connected.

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
