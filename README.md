# SENG 350 Distributed Observer with Ice

## Project structure and generated data

This java project has 4 independently runnable modules:`broker`, `server`, `client`, and `display`.

!!If any of the steps are not performed on the elw-b238 lab machines, they may require different setup. For example, these lab machines have synchronized file systems, and you may need to clone/build/validate hostnames across different machines in different setups.

### Data & Results

- `experiments/<RUN_ID>/<hostname>/` holds run outputs separated by host. client samples
  are under `clients-group-<group>/raw-metrics/` as per-client CSV files.
- `experiments/<RUN_ID>/test-configurations.txt` records the used settings. Host CPU data is written as `host-metadata.csv`. The benchmark
  collector reads client CSVs and host metadata from this checkout and writes
  combined data and aggregate reports under `experiments/<RUN_ID>/aggregate/`.
- `results/` contains the maintained benchmark plots, spreadsheet, and written
  results summary. 
- Scripts in scripts/ are used to run the distributed test.

General-interest and OCC display callbacks are started asynchronously so their initial response times do not demonstrate image ingestion latency.
Critical and risk notifications to their originating bus are started synchronously.
General interest delivery rate is calcuated through client instances tracking successful total deliveries to maintain decoupled server/client architecture.

## Distributed lab deployment

The lab machines are named `elw-b238-02` through `elw-b238-09`: clients are
machines 2-7, the OCC display is machine 8, and the server is machine 9. Log in to a machine and clone the repository. Build once on one machine and the shared file folders under your username should synchronize across each lab machine. Double-check prior to building to ensure all machines files are synchronized, then build once, and ensure the build is present on all machines.

```bash
./gradlew clean build
```

Ensure lab machines have all dependencies installed, including Java 17 and zeroC Ice.
Ensure the hostnames resolve between lab machines and allow TCP `10000` and
`8000` on the server and `42000-42001` on the OCC machine.

Choose one `RUN_ID` for the whole distributed test and pass the same value to
every lab script on every machine (for example, replace `20261204-150000`
below with the run's date and time). Ensure before starting each script that the value of RUN_ID is the same across machines. If omitted, each script creates a local
timestamp-based run ID, so separately started machines will not be grouped. You may have to wait up to a minute for the shared file folders across machines are synchronize and all folders are present on one machine.



# Distributed Test Harness Guide

How to run Need 1 tests across the lab hosts and collect their raw logs, benchmark CSVs, aggregates, and plots.

## Lab host roles

| Host | Role |
| --- | --- |
| `elw-b238-02` through `elw-b238-07` | Bus client hosts|
| `elw-b238-08` | OCC notification displays |
| `elw-b238-09` | Broker and central ingestion server |

The role launchers require the generated JARs and do not build them. Confirm the same source revision is checked out everywhere.

## Choose and record a test configuration

Pick a unique `RUN_ID` and reuse it for the server, both displays, and every client host.
Each client command takes these positional arguments:

```text
<auto> <server-host> <images-per-bus> <interval-ms> <critical-percent> <risk-percent> [normal-percent]
```

The required environment variable `TOTAL_BUS` distributes an exact fleet size
as evenly as possible across six client hosts. Set it to the same value in the
synchronized client panes.

| Fleet target | `TOTAL_BUS` allocation in host-group order |
| ---: | --- |
| 10 | `2,2,2,2,1,1` |
| 50 | `9,9,8,8,8,8` |
| 100 | `17,17,17,17,16,16` |

### 1. Start the server on machine 9

In a terminal, SSH to the server with the -X option for display, change to the project directory, and leave
the server command running:

```bash
ssh -X elw-b238-09
cd /path/to/seng350 (SENG350/final_project/seng350)
RUN_ID=20261204-150000 bash scripts/run-lab-server.sh elw-b238-09
```

Broker/server logs and archived images are stored automatically in
`experiments/<RUN_ID>/elw-b238-09/server/` and
`storage/lab/<RUN_ID>/elw-b238-09/server/`. Press Ctrl-C in this terminal to
stop both services.

### 2. Start both OCC displays on machine 8

In 2 terminal sessions, SSH to the OCC
machine and start one display process in each terminal with -X option for displaying the dashboard:

```bash
ssh -X elw-b238-08
cd /path/to/seng350 (SENG350/final_project/seng350)
RUN_ID=20261204-150000 bash scripts/run-lab-display.sh occ-1 elw-b238-08 elw-b238-09
```

```bash
ssh -X elw-b238-08
cd /path/to/seng350 (SENG350/final_project/seng350)
RUN_ID=20261204-150000 bash scripts/run-lab-display.sh occ-2 elw-b238-08 elw-b238-09
```

The displays use callback ports `42000` (`occ-1`) and `42001` (`occ-2`). Keep
both processes running to receive alerts. Each process creates its own folder
beneath `experiments/<RUN_ID>/<hostname>/`, so hosts and display instances do
not write into the same folder.

### 3. Start all six client hosts with tmux

From a new terminal session,start a new tmux session:

```bash
tmux kill-session -t lab-clients 2>/dev/null; tmux new-session -d -s lab-clients; for i in {1..5}; do tmux split-window -t lab-clients:0; done; tmux select-layout -t lab-clients:0 tiled; tmux attach-session -t lab-clients
```
Ensure you have six panes. If not, split the current pane using `Ctrl + b, then %` until you have 6 panes.

Do the following:

`ctrl+b, then :, 'setw synchronize-panes on', enter.`

. Now commands and text you type go to all six panes. Change to the
project directory on every remote machine (replace the path with where you
cloned this project):

```bash
cd /path/to/seng350 (SENG350/final_project/seng350)
```

Then type and submit the client command once. Hostname detection picks the
right group via `auto`.(machine 7 is group 1 through machine 2 as group 6). By default,
each host starts four clients (24 total):

```bash
RUN_ID=TEST_RUN TOTAL_BUS=10 bash scripts/run-lab-clients.sh auto elw-b238-09 100 200 50 10 10
```

The options are server hostname, image count, frequency in milliseconds,
critical-event percentage, risk-event percentage, and (optionally) normal-event
percentage. The example runs 10 buses with 100 images each and a 50% critical,
10% risk, 10% normal, and 30% general-interest mix. Omit the final percentage
or set it to `0` to disable normal events; for an all-normal run, use `0 0 100`
for the critical, risk, and normal percentages. Their sum must not exceed 100%.
All six hosts use the same workload settings. Set `TOTAL_BUS` on all six hosts
to distribute the exact fleet size as evenly as possible. There is no fixed
600-bus cap; each client process needs a unique callback port, so the usable
maximum depends on the configured callback base port and available TCP ports.
For exact 10-, 50-, and 100-bus runs, use `TOTAL_BUS=10`,
`TOTAL_BUS=50`, or `TOTAL_BUS=100`; the per-host allocations are 2/2/2/2/1/1,
9/9/8/8/8/8, and 17/17/17/17/16/16 in host-group order. Groups assigned zero
buses exit normally.

Client IDs are unique per host group (`lab-bus-g<group>-<slot>`). Callback
ports are allocated contiguously across the fleet, beginning at 41000 by
default, so all six client hosts must use the same `TOTAL_BUS` and
`CLIENT_CALLBACK_BASE_PORT`. Per-host client logs and CSVs are written to:

```text
experiments/<RUN_ID>/<client-host>/clients-group-<group>/
```



Each client also writes a per-message metrics CSV under
`experiments/<RUN_ID>/<hostname>/clients-group-<group>/raw-metrics/`.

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

For a smaller rate sensitivity sweep, run 100 buses at 1000 ms, 200 ms, and 50 ms intervals.

## Collect raw results and generate plots

Wait until all six clients have completed. Measure fleet duration from the start of the first client to the completion of the last. Feed that elapsed duration in seconds to the benchmark collector script.

```bash
RUN_ID=20261204-150000
TOTAL_BUS=24 IMAGE_COUNT=100 bash scripts/collect-lab-benchmark.sh "$RUN_ID" 24.7
```
Replace `24.7` with the duration.
Use the same `TOTAL_BUS` value for collection as for the client run.
Set `IMAGE_COUNT` if the clients
sent a different number of images. Reports are generated in 
`experiments/<RUN_ID>/aggregate/`.


You should see:

 `throughput.svg`, `critical-latency.svg`,
`jitter.svg`, `success-rates.svg`, `scale-summary.csv`, and
`distributed-benchmark.xlsx`. 
