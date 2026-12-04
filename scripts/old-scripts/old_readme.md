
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
