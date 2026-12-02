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
