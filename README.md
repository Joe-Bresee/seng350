# SENG 350 Distributed Observer with Ice

## Project structure and generated data

This is a Gradle multi-project Java application. The root build includes four
independently runnable modules: `broker`, `server`, `client`, and `display`.
Each module keeps Java source in `src/main/java/` and resources in
`src/main/resources/`. The root `Callback.ice` file is the source contract for
the Ice interfaces and data types shared by the modules.

```text
.
├── broker/                 Broker registry service
├── client/                 Bus simulator, screenshot capture, client callbacks
├── display/                OCC alert display
├── server/                 Image ingestion, storage, and alert processing
├── Callback.ice            Ice Slice contract (source of generated bindings)
├── Demo/                   Generated/checked-in Ice Java bindings
├── scripts/                Build, launch, benchmark, collection, and report scripts
├── experiments/<RUN_ID>/   Per-run logs, metrics, configuration, and aggregates
├── storage/                Archived images (including lab-run image archives)
├── results/                Checked-in benchmark plots, workbook, and report
├── build.gradle            Shared Gradle and Ice Slice build configuration
├── settings.gradle         Gradle module list
└── gradlew                 Gradle wrapper
```

Gradle generates module-specific Ice Java sources beneath each module's
`build/generated-src/slice2java/` directory, then writes compiled classes and
JARs under that module's `build/` directory (for example,
`server/build/libs/server.jar`). These are build outputs, not the source of
truth; edit `Callback.ice` or the module Java sources instead of generated
bindings. The root and module `build/` directories are also where temporary
compiler and build metadata is kept.

### Screenshots and image storage

The client creates each frame in memory: with a graphical desktop it captures
and resizes the screen, and in headless mode it renders a synthetic bus frame.
It encodes the frame as JPEG bytes and sends it with the bus ID, event tag, and
timestamp. The client does not keep a separate screenshot directory. The server
archives accepted images beneath `./storage/<busId>/` by default, using the
event tag and message timestamp in the filename; duplicate timestamps receive
a numeric suffix. The `storage.root` Java property can change the archive
root. Lab scripts set it to
`storage/lab/<RUN_ID>/<hostname>/server/`, resulting in a separate bus-ID
directory per run and server host. `storage/` is ignored by Git because it
contains runtime image data.

### Logs, benchmark data, and results

- `experiments/<RUN_ID>/<hostname>/` holds host-specific run output. Server,
  broker, display, and client processes write their logs there; client samples
  are under `clients-group-<group>/raw-metrics/` as per-client CSV files.
- `experiments/<RUN_ID>/test-configurations.txt` records the effective role
  settings. Host CPU metadata is written as `host-metadata.csv`. The benchmark
  collector downloads client CSVs and writes combined data and aggregate
  reports under `experiments/<RUN_ID>/aggregate/`. Distributed hosts keep
  separate local copies unless their project directories share storage.
- `results/` contains the maintained benchmark plots, spreadsheet, and written
  results summary. Use the scripts in `scripts/` to run/collect experiments;
  generated run data belongs under `experiments/`, not in the source folders.
- `data/` is reserved for local input or scratch datasets and is ignored by
  Git. Preserve raw benchmark evidence when preparing a submission.

General-interest and OCC display callbacks are dispatched asynchronously so
their response time does not extend image-ingestion acknowledgement latency.
Critical and risk notifications to their originating bus remain synchronous so
their measured acknowledgement includes targeted alert delivery. The server
limits outstanding asynchronous callbacks with the `notification.max.inflight`
JVM property (default `20000`); a callback that cannot be admitted is counted
as dropped, not delivered. Ingest receipts distinguish `notificationsQueued`
from `notificationsDelivered` for this reason. Bus clients keep their callback
adapters active for a 3-second drain period after sending; adjust this with the
`client.notification.drain.ms` JVM property when running clients directly.

Each client writes a `*-notifications.csv` sidecar with callback counts actually
received. The lab collector requires these sidecars and combines their
general-interest counts with per-message expected fan-out counts. Thus
`general_interest_delivery_rate` measures received callbacks, not callbacks
merely queued by the server.

This project uses ZeroC Ice Slice contracts for image submissions, observer
notifications, MVC subject operations, and a broker service registry.

## Build

```bash
./gradlew clean build
```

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
`8000` on the server, `41000-41599` on the clients, and `42000-42001` on the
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

From two terminals in the active graphical desktop session, SSH to the OCC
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
The display requires an active graphical `DISPLAY`. A plain SSH session may
not provide one; use terminals on the OCC desktop, or configure SSH X11
forwarding and an X server on the computer where you want the windows shown.

### 3. Start all six client hosts together with tmux

From your local terminal (not inside SSH), paste this block to create a tmux
session with six panes and connect each pane to a client:

```bash
tmux kill-session -t lab-clients 2>/dev/null; tmux new-session -d -s lab-clients; for i in {1..5}; do tmux split-window -t lab-clients:0; done; tmux select-layout -t lab-clients:0 tiled; tmux attach-session -t lab-clients
# synchronize-panes
ctrl+b, then :, 'setw synchronize-panes on', enter.
```

Press Enter. Now commands and text you type go to all six panes. Change to the
project directory on every remote machine (replace the path with where you
cloned this project):

```bash
cd /path/to/seng350 (SENG350/final_project/seng350)
```

Then type and submit the client command once. Hostname detection picks the
right group (machine 7 is group 1 through machine 2 as group 6). By default,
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
All six hosts use the same workload settings. Set `NUM_BUS` to choose a per-host client count (1-100),
or set `TOTAL_BUS` on all six hosts to distribute an exact fleet size as evenly
as possible. For exact 10-, 50-, and 100-bus runs, use `TOTAL_BUS=10`,
`TOTAL_BUS=50`, or `TOTAL_BUS=100`; the per-host allocations are 2/2/2/2/1/1,
9/9/8/8/8/8, and 17/17/17/17/16/16 in host-group order. Setting `NUM_BUS=2`
on every host instead starts 12 buses, not 10. `NUM_BUS` and `TOTAL_BUS` are
mutually exclusive. Groups assigned zero buses exit normally.

Each client has a unique ID `lab-bus-g<group>-<slot>` and a fixed callback port
in its host group's 100-port block (`41000-41599` by default), so varying
counts does not collide across hosts. Start the server and both OCC displays
before launching the client commands so the service and alert observers are
ready. When finished, leave tmux with `Ctrl-b` then `d` (detach); reconnect later with
`tmux attach-session -t lab-clients`.

Each client also writes a per-message metrics CSV under
`experiments/<RUN_ID>/<hostname>/clients-group-<group>/raw-metrics/`. After all
six client commands finish, collect and aggregate the CSVs from a machine with
SSH/SCP access to the client hosts. Supply the same `TOTAL_BUS` (or a matching
explicit `BUS_COUNTS` distribution) used for the clients, plus the measured
fleet-wide test duration (from the first client workload starting until the
last one finishes):

```bash
RUN_ID=20261204-150000
TOTAL_BUS=24 IMAGE_COUNT=100 bash scripts/collect-lab-benchmark.sh "$RUN_ID" 24.7
```

For a 10-bus run, use `TOTAL_BUS=10` both when starting clients and when
collecting. If clients were started with explicit per-host `NUM_BUS` values,
set the matching six counts in `BUS_COUNTS`, for example
`BUS_COUNTS=2,2,2,2,1,1`. The collector uses the six documented client hostnames
by default. Set
`REMOTE_PROJECT_DIR` if the project is checked out at a different absolute path
on the remote hosts; set `IMAGE_COUNT` if the clients sent a different number
of images. Alternatively, pass six client hostnames after the duration. The
collector downloads the expected per-client metric CSVs, validates the CSV
columns and sample counts, and writes combined raw data, aggregate metrics,
host allocation, per-machine CPU metadata (server, display, and all six client
hosts), and report artifacts under
`experiments/<RUN_ID>/aggregate/`. Preserve the original per-host logs and CSVs
as benchmark evidence as well.

### 4. Collect benchmark logs and plots

See `testing_harness.md` for additional testing guidance.
