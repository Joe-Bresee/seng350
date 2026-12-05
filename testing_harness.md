# Distributed Test Harness Guide

This guide describes how to run Need 1 tests across the lab hosts and collect their raw logs, benchmark CSVs, aggregates, and plots. It uses the distributed lab scripts, not the single-machine runner.

## Lab host roles

| Host | Role |
| --- | --- |
| `elw-b238-02` through `elw-b238-07` | Bus client hosts; script groups are 6 through 1 respectively |
| `elw-b238-08` | OCC notification displays |
| `elw-b238-09` | Broker and central ingestion server |

Use Linux with Java 17 and the ZeroC Ice Slice compiler. Clone/copy the same project revision to all hosts and build on every host before a run. Hostnames must resolve between machines. Allow TCP ports `10000` and `8000` on the server, `41000-41599` on clients, and `42000-42001` on the display host. The scripts use the machine hostnames for Ice endpoints/callbacks.

## Build on all hosts

On each of the eight machines, from the project directory, run:

```bash
./gradlew clean build
```

The role launchers require the generated JARs and do not build them. Confirm the same source revision is checked out everywhere.

## Choose and record a test configuration

Pick a unique run ID and reuse it for the server, both displays, and every client host. Example:

```text
RUN_ID=20261204-10bus-mixed
```

The run ID identifies output under `experiments/<RUN_ID>/`; it does not transfer files or synchronize clocks. Client logs, manifests, and per-client metrics remain on the host that produced them until collected. Use a fresh run ID for each scenario/repetition to preserve raw evidence.

Each client command takes these positional arguments:

```text
<auto> <server-host> <images-per-bus> <interval-ms> <critical-percent> <risk-percent> [normal-percent]
```

The environment variable `TOTAL_BUS` distributes an exact fleet size as evenly as possible across six client hosts. Set it to the same value in the synchronized client panes. It supports up to 600 clients (100 per host). `NUM_BUS` instead sets a per-host client count; it must not be set together with `TOTAL_BUS`. If using different `NUM_BUS` values on hosts, remember the six counts in host-group order for collection.

| Fleet target | `TOTAL_BUS` allocation in host-group order |
| ---: | --- |
| 10 | `2,2,2,2,1,1` |
| 50 | `9,9,8,8,8,8` |
| 100 | `17,17,17,17,16,16` |

Host-group order is machines `elw-b238-07`, `-06`, `-05`, `-04`, `-03`, `-02`. For a target smaller than six, some hosts are assigned zero clients and their launchers exit successfully without starting a client. `TOTAL_BUS` is the easiest choice when broadcasting one identical command to all six synchronized tmux panes.

The load generator's `IMAGE_COUNT` is images per bus, not total messages. Approximate total dispatched messages are `TOTAL_BUS * IMAGE_COUNT`. The event tags are assigned deterministically in each client's sequence: critical, risk, and normal counts are rounded down from their percentages; the remainder is `GENERALINTEREST`. `NORMAL` messages are archived and acknowledged without generating an alert or client notification. For example, 100 images with 50% critical, 10% risk, and 10% normal gives 50 `CRITICAL`, 10 `RISK`, 10 `NORMAL`, and 30 `GENERALINTEREST` per bus. Interval `200` means each client waits 200 ms after each synchronous send completes; interval `0` is unpaced saturation, not a fixed offered rate.

## Start the server

On machine 9, leave this process running for the whole test:

```bash
ssh elw-b238-09
cd /path/to/seng350
RUN_ID=20261204-10bus-mixed bash scripts/run-lab-server.sh elw-b238-09
```

The launcher starts the broker and server and waits until both are ready. Server and broker logs are under `experiments/<RUN_ID>/elw-b238-09/server/`; archived images are under `storage/lab/<RUN_ID>/elw-b238-09/server/`. Stop the launcher with Ctrl-C after all clients and collection preparation are done.

## Start the OCC displays

On machine 8, use two terminals in a graphical session (or a correctly configured X11-forwarded session). Start one display in each terminal and leave both running:

```bash
ssh -X elw-b238-08
cd /path/to/seng350
RUN_ID=20261204-10bus-mixed bash scripts/run-lab-display.sh occ-1 elw-b238-08 elw-b238-09
```

```bash
ssh -X elw-b238-08
cd /path/to/seng350
RUN_ID=20261204-10bus-mixed bash scripts/run-lab-display.sh occ-2 elw-b238-08 elw-b238-09
```

The displays listen on callback ports 42000 and 42001. Verify both windows/processes are active before starting clients when testing OCC notification visualization.

## Start the clients

### Run an exact fleet size (recommended)

Start all six client hosts around the same time. For example, open a local tmux session with one pane per client host, SSH into each machine, and change to the project directory. Enable synchronized panes only after each pane is connected and ready. Then submit this command once to all panes:

```bash
RUN_ID=20261204-10bus-mixed TOTAL_BUS=10 bash scripts/run-lab-clients.sh auto elw-b238-09 100 200 50 10 10
```

This runs 10 buses, 100 images per bus (1,000 messages total), a 200 ms post-send interval, and 50% critical / 10% risk / 10% normal / 30% general-interest event mix. Omit the final normal percentage (or pass `0`) to disable normal events. Repeat for 50 and 100 buses by changing `TOTAL_BUS` and the run ID. The script starts one process per bus assigned to that host; each host launcher waits until its processes complete.

To set a count independently on each host instead, use `NUM_BUS` with no `TOTAL_BUS`, for example `RUN_ID=... NUM_BUS=2 bash scripts/run-lab-clients.sh auto elw-b238-09 100 200 50 10`. This starts two buses on each host (12 fleet-wide), so it is not an exact 10-bus configuration. If setting different per-host values, set `NUM_BUS=0` is not accepted; leave a host out by using a fleet `TOTAL_BUS` distribution instead.

Client IDs are unique per host group (`lab-bus-g<group>-<slot>`). Callback ports use a reserved 100-port block per host group, beginning at 41000 by default. Per-host client logs and CSVs are written to:

```text
experiments/<RUN_ID>/<client-host>/clients-group-<group>/
```

Each client produces a log and a `raw-metrics/<bus-id>.csv` with one row per attempted image. The launcher prints a final client summary with archive/notification success, latency standard deviation, and throughput. A successful launcher exit and one complete CSV per expected bus are initial checks; collection performs strict CSV/sample validation.

## Test scenarios

Use a new run ID for every scenario and repetition. Keep image count, interval, event percentages, source revision, and host placement fixed when comparing fleet sizes.

| Purpose | Fleet | Images per bus | Interval | Critical | Risk | Expected mix |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| Functional broadcast path | 10 | 20 | 200 ms | 0% | 0% | 100% general-interest |
| Targeted critical alert path | 10 | 20 | 200 ms | 100% | 0% | 100% critical |
| Targeted risk path | 10 | 20 | 200 ms | 0% | 100% | 100% risk |
| Normal archive/no-alert path | 10 | 20 | 200 ms | 0% | 0% | Set normal to 100%; no alerts |
| Mixed integration | 10 | 100 | 200 ms | 50% | 10% | Set normal to 10%; 30% general-interest, 10% risk, 10% normal, 50% critical |
| Scale benchmark | 10, 50, 100 | 200-500 | 200 ms | 50% | 10% | 40/10/50 mix |
| Saturation benchmark | 10, 50, 100 | 200-500 | 0 ms | 50% | 10% | 40/10/50 mix |
| Broadcast fan-out | 100 | 200-500 | 0 ms | 0% | 0% | 100% general-interest |
| Critical latency focus | 100 | 200-500 | 0 ms | 100% | 0% | 100% critical |

For report-quality performance measurements, perform five repetitions for each benchmark setting. Retain every raw run and use the median across repetitions for comparisons. For a smaller rate sensitivity sweep, run 100 buses at 1000 ms, 200 ms, and 50 ms intervals. The nominal offered rate is approximately

$$
\text{offered messages/sec} \approx \text{bus count} \times \frac{1000}{\text{interval in ms}}
$$

but actual throughput can be lower because the client waits for each synchronous send/acknowledgement before sleeping. At 0 ms, measure unpaced capacity rather than assuming a target send rate.

For functional checks, confirm all messages are archived under the run's storage tree; critical and risk alerts are targeted only to the originating bus; general-interest notifications reach all expected active subscribers; and displays receive notifications while running. The implementation has dynamic subscribe/unsubscribe and server registration mechanisms; for lifecycle/resilience checks, record client join/leave behavior and any server/broker interruption, recovery time, and lost messages separately from steady-state throughput runs.

## Collect raw results and generate plots

Wait until all six client launchers have completed. Measure fleet duration from the start of the first client workload to the completion of the last. Supply that elapsed duration in seconds to the collector. On a machine with SSH/SCP access to the six client hosts, run:

```bash
RUN_ID=20261204-10bus-mixed
TOTAL_BUS=10 IMAGE_COUNT=100 bash scripts/collect-lab-benchmark.sh "$RUN_ID" 24.7
```

Replace `24.7` with the measured duration. Set the same `TOTAL_BUS` as the client run and set `IMAGE_COUNT` to the actual per-client image count. The collector downloads the expected CSVs from all six hosts, validates the CSV headers and per-client sample count, then writes:

```text
experiments/<RUN_ID>/aggregate/collected-raw/   downloaded per-bus CSV files
experiments/<RUN_ID>/aggregate/raw-messages.csv combined per-message data
experiments/<RUN_ID>/aggregate/run-summary.csv  calculated run metrics
experiments/<RUN_ID>/aggregate/host-allocation.csv
experiments/<RUN_ID>/aggregate/host-environment.csv  CPU counts for server, display, and each client host
experiments/<RUN_ID>/aggregate/collected-host-metadata/ original per-host CPU metadata files
experiments/<RUN_ID>/aggregate/report/          plots, scale summary, workbook
```

Each role launcher records one host metadata CSV under
`experiments/<RUN_ID>/<hostname>/host-metadata.csv`. The collector retrieves
metadata from the server (`SERVER_MACHINE`, default `elw-b238-09`), display
(`DISPLAY_MACHINE`, default `elw-b238-08`), and all six client hosts. Set
`SERVER_MACHINE` and `DISPLAY_MACHINE` if your lab hostnames differ; client
hostnames can be supplied using the collector's existing six-host arguments.
The aggregate distinguishes physical cores, online logical CPUs, and logical
CPUs available to the process (`nproc`). Run each role launcher on every
machine, including client hosts assigned zero buses, before collection so the
corresponding host metadata exists.

The report directory contains `throughput.svg`, `critical-latency.svg`,
`jitter.svg`, `success-rates.svg`, `scale-summary.csv`, and
`distributed-benchmark.xlsx`. A collector invocation summarizes the run ID
passed to it; it does not calculate medians across separate run IDs. For five
repetitions, keep each run's raw CSV and summary intact, then calculate the
median across the five corresponding `run-summary.csv` rows when preparing the
final comparison (or copy the CSV rows into a separate analysis workbook).

For clients started with manually chosen per-host `NUM_BUS` counts, pass the matching six counts in host-group order instead of `TOTAL_BUS`:

```bash
BUS_COUNTS=2,2,2,2,1,1 IMAGE_COUNT=100 bash scripts/collect-lab-benchmark.sh "$RUN_ID" 24.7
```

The collector defaults to client hosts `elw-b238-07` through `elw-b238-02`. If their checkout path differs from the current host, set `REMOTE_PROJECT_DIR=/absolute/path/to/seng350`. To use different hostnames, provide all six after the duration:

```bash
TOTAL_BUS=10 IMAGE_COUNT=100 REMOTE_PROJECT_DIR=/path/to/seng350 \
  bash scripts/collect-lab-benchmark.sh "$RUN_ID" 24.7 host-07 host-06 host-05 host-04 host-03 host-02
```

The run summary includes archived throughput using the measured fleet duration; archive and notification success rates; general-interest delivery ratio; mean and p95 acknowledgement latency; latency standard deviation; and mean/p95 absolute latency change. It also reports critical-only mean/p95 latency and standard deviation. Review the report output for plots and spreadsheet artifacts, then retain it together with the original per-host logs, manifests, raw metrics, and storage evidence.

## Interpretation and environment records

- Use archived-message throughput, not dispatched-message count, as the numerator. The collector derives throughput as archived messages divided by the fleet duration supplied.
- The client CSV records synchronous send-to-acknowledgement latency; that acknowledgement covers archiving and notification handling. The CSV does not provide a separate server-side timestamp for image identification, so describe this measurement precisely as acknowledgement/alert-path latency.
- The collector's primary jitter value is latency standard deviation (`latency_stddev_ms`). It also reports the per-message absolute change from the preceding latency as a separate jitter series. State which one each chart uses.
- The measured success rates are archiving and notification delivery. General-interest broadcast delivery is aggregated separately. Preserve the client completion summaries to aid diagnosis.
- For every result, record run ID, host allocation, client and image counts, event mix, interval, measured duration, Git revision, Java version, CPU core count, memory, OS, server thread-pool settings, and any network/display issue. The aggregate `host-environment.csv` records physical cores and logical CPU counts per role host; add memory, OS, Java version, Git revision, and any issues to the report notes or an accompanying run record.
- Do not combine CSVs from different run IDs or use the same output directory for repeated measurements. One new run ID per repetition keeps the collected evidence isolated.
