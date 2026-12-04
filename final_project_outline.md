# SENG 350: Software Architecture — Fall 2026

## Final Project Submission Specifications

University of Victoria — Department of Computer Science / SENG 350

### Consolidated Submission: Integrated Architectural Design & Implementation (Phases 2 & 3)

### Project Milestone and Submission Update

- **Final phase consolidation:** Phase 2 (Architectural Design) and Phase 3 (Implementation & Evaluation) are merged into this comprehensive final deliverable.
- **Core system focus:** The project addresses the Public Transport System (PTS) domain. Teams must deliver one unified architectural design for both operational needs, but implement only Need 1, including the Broker pattern.
- **Performance quality attribute:** Both the architectural model and implementation benchmarks must focus on high-throughput, low-latency, resilient communication under scaled, fleet-simulated operating conditions.

---

## 1. Executive Overview and Problem Context

This final project submission requires teams to synthesize their architecture design and technical implementation into a unified engineering release. The client organization exhibits two distinct operational requirements that must be harmonized within a single software architecture:

1. **Client Need 1 — Real-Time Safety, Ingestion Processing, and Action Notifications:** Continuously capture and stream vehicle camera frames simulated as screenshots. Each message includes a bus ID, timestamp, and one of the text tags `NORMAL`, `RISK`, `CRITICAL`, or `GENERALINTEREST`. Messages are sent every $N$ (parameterized) milliseconds per bus. The system must provide automated image archiving, sub-second emergency driver notifications, and operational dispatching.
2. **Client Need 2 — Offline Batch Travel-Speed Analytics:** Compute historical route transit velocities at high throughput over multi-gigabyte archival datasets using distributed processing.

---

## 2. Deliverable 1: Unified Architectural Design

The primary deliverable for the architectural design phase is a single, comprehensive UML Deployment Diagram that integrates the end-to-end software architecture for both Need 1 and Need 2 into a coherent system architecture. Teams must not deliver separate or disjointed diagrams. The target architecture must clearly satisfy the Performance quality attribute while addressing the specific load constraints of each physical and virtual execution nodes.

### 2.1 Need 1 Additional Design Requirement: Broker Architectural Pattern

Teams must present the refined, final version of the real-time processing architecture developed during labs and Assignment 2, incorporating the Broker architectural pattern. The deployment diagram must explicitly show the following participants:

- **Client and client-side proxy:** Encapsulate camera image capture and packaging, expose interface calls, and define the responsibility split between the client and proxy.
- **Central Broker component:** Maintains the registry of active services and subscribers, provides server-locator repositories, and routes invocation messages. This decouples mobile fleet components from central processing servers. Select the most appropriate variant: direct-call or forwarding-call.
- **Server-side proxy and concrete server:** Receive marshaled byte streams, unpack image payloads, dynamically manage the `./storage/<busId>/` filesystem hierarchy, and trigger image processing.
- **Publish-subscribe integration:** Decouples reverse notifications: one-to-all broadcasts for `GENERALINTEREST` and one-to-one targeted alerts for `CRITICAL` events. Show how the Broker coordinates callback proxies.
- **MVC integration:** Decouples Model, View, and Controller components to display real-time alerts on OCC operators' computers.

### 2.2 Need 2 Design Requirements: Horizontal Scaling & Distributed Processing

To process historical travel datagrams stored in multi-gigabyte datasets without bottlenecking the real-time streaming pipeline, the design must incorporate patterns for horizontal scaling and distributed processing (e.g., Master-Worker, MapReduce, or pipelined data processing). The specification must detail at least the following:

- **Architectural partitioning:** Clearly separate the Real-Time Stream Layer (Speed Layer) from the Historical Batch Processing Layer to avoid disk I/O contention.
- **Master/coordinator node:** Decomposes monthly GPS logs and route geometry files into independent computation tasks (e.g., by line ID, route direction, and time interval) and balances workload queues.
- **Worker compute cluster:** Uses a horizontally scalable array of processing nodes to execute speed-calculation algorithms concurrently.
- **Parallel and memory architecture:** Show and explain in deployment-diagram comments the selected Flynn architecture (SIMD or MISD) and appropriate memory model (UMA, NUMA, or NORMA).

### 2.3 Computing Node Processing Load

The deployment diagram must clearly show the execution environment, assigned software artifacts and components, communication protocols, and estimated processing load for each processing-node type.

---

## 3. Deliverable 2: Software Implementation and Empirical Evaluation

For the implementation phase, student teams are required to implement and experimentally evaluate **ONLY Need 1**. No implementation or coding is required for Need 2. The codebase developed in Assignment 2 must be extended to fully realize the Broker architectural pattern, ensuring consistency with the submitted deployment diagram.

### 3.1 Need 1 Implementation Scope & Code Requirements

Teams must demonstrate a functional, robust distributed system utilizing the Ice middleware, incorporating the following functional and structural mechanisms, in addition to those included in Assignment 2:

- **Slice contract definitions:** Define formal interfaces and image-message structures for all interactions, including observer notifications, MVC interactions, Broker registry interfaces, and any other patterns used in the solution.
- **Broker service locator:** Implement an intermediary Broker that dynamically registers server endpoints and resolves proxy references for software clients, eliminating hardcoded server IP addresses in bus clients.
- **Filesystem hierarchy creation:** The central server must dynamically verify and create local storage folders under `./storage/<busId>/`, archiving incoming images with chronological timestamps.
- **Decoupled notification routing:** Broadcast `GENERALINTEREST from BUSID` to all active bus-software observers. On detection of a `CRITICAL` event, send `ACTION for BUSID` exclusively to the originating vehicle.
- **Dynamic management:** Dynamically attach and detach clients and servers in the Broker registry as they activate and deactivate at runtime.

### 3.2 Empirical Performance Evaluation Metrics

Benchmark the software using automated workload generators that simulate varying numbers of concurrent bus connections (e.g., 10, 50, and 100 buses). Deploy clients across different processing nodes and account for each node's core capacity. Collect, plot, and analyze the four performance metrics below.

| Performance metric | Operational definition | Measurement methodology |
| :--- | :--- | :--- |
| **Throughput** (messages/sec) | Volume of message transactions successfully ingested, stored, and acknowledged per unit of time. | Divide the total number of processed messages by the test duration across multi-client concurrency sweeps. |
| **Critical-image identification and alert-notification latency** (milliseconds) | Wall-clock time from initial client-side image transmission to completed storage and alert notification (round-trip time). | Record timestamps at client send, server processing, and notification receipt by the client. |
| **Jitter** (variance) | Statistical dispersion or standard deviation of packet-delivery latency. | Calculate the standard deviation of latency distributions under high concurrency. |
| **Success rate** (percentage) | Proportion of sent image messages successfully received, unpacked, persisted, and routed without corruption or loss. | Under peak-burst stress tests, calculate archiving success as `(Messages Successfully Archived / Total Messages Dispatched) * 100%`; calculate notification success as `((GENERALINTEREST Notifications Received by All Clients / Number of Clients) / GENERALINTEREST Messages Dispatched by All Buses) * 100%`. |

---

## 4. Submission Package and Delivery Requirements

All project artifacts must be compiled into a single archive (ZIP format) named according to the course convention (`SENG350_FinalProject_GroupXX.zip`) and submitted on Brightspace by the final deadline. The submission package must include the following components:

- **Consolidated technical report (PDF):** A formal report of no more than 15 pages containing the architectural rationale, integrated UML deployment diagram, detailed node-load analysis, Broker pattern mapping, and benchmark analysis with graphs for throughput, latency, jitter, and success rate.
- **Source code repository and build automation:** Cleanly organized Java source code, including Slice contracts (`.ice`), the Broker, OCC Central Ingestion Server, Bus Simulator, and automated client test harness, stored in the team GitLab space. Include clear README instructions for compilation and execution.
- **Raw benchmark datasets:** Include benchmark plots in Excel and exported CSV logs containing raw execution timings, latency, and calculated throughput values supporting the report figures.
