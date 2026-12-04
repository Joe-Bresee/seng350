# SENG 350 Distributed Observer with Ice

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
# create 4 panes
tmux kill-session -t lab-clients 2>/dev/null; tmux new-session -d -s lab-clients; for i in {1..5}; do tmux split-window -t lab-clients:0; done; tmux select-layout -t lab-clients:0 tiled; tmux attach-session -t lab-clients
# create 2 more panes
tmux split-window -t lab-clients:0 && tmux split-window -t lab-clients:0 && tmux select-layout -t lab-clients:0 tiled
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
right group (machine 7 is group 1 through machine 2 as group 6):

```bash
RUN_ID=TEST_RUN bash scripts/run-lab-clients.sh auto elw-b238-09 100 200 50 10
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

### 4. Collect data logs and plots by running bash `scripts/collect-lab-benchmark.sh`.