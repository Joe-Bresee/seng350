# SENG 350: Software Architecture Fall 2026 | Final Project Submission Specifications

**UNIVERSITY OF VICTORIA - DEPARTMENT OF COMPUTER SCIENCE / SENG 350**

## Final Project Deliverable Specifications
**Consolidated Submission: Integrated Architectural Design & Implementation (Phases 2 & 3)**

### Project Milestone & Submission Update
* **Final Phase Consolidation:** The remaining two project phases—Phase 2 (Architectural Design) and Phase 3 (Implementation & Evaluation)—are formally merged into this single comprehensive final deliverable.
* **Core System Focus:** The project synthesizes the Public Transport System (PTS) domain. Teams must deliver a single, unified architectural design for both operational needs, but are required to implement code only for Need 1 (including the Broker pattern).
* **Focus on the Performance Quality Attribute:** Both the architectural modeling and empirical implementation benchmarks must center on high-throughput, low-latency, and resilient communication under the fleet-simulated, scaled operating conditions.

---

## 1. Executive Overview & Problem Context
This final project submission requires teams to synthesize their architecture design and technical implementation into a unified engineering release. The client organization exhibits two distinct operational requirements that must be harmonized within a single software architecture:

1. **Client Need 1 (Real-Time Safety, Ingestion Processing, Notification of Actions):** Continuous capture and streaming of vehicle camera frames simulated as screenshots in messages accompanied with bus ID, timestamp, and text tags: `NORMAL`, `RISK`, `CRITICAL`, `GENERALINTEREST`, sent every $N$ (parameterized) milliseconds per bus, with automated image archiving, sub-second emergency driver notification, and operational dispatching.
2. **Client Need 2 (Off-Line Batch Travel Speed Analytics):** Distributed high-throughput computation of historical route transit velocities over multi-gigabyte archival datasets.

---

## 2. Deliverable 1 - Unified Architectural Design
The primary deliverable for the architectural design phase is a single, comprehensive UML Deployment Diagram that integrates the end-to-end software architecture for both Need 1 and Need 2 into a coherent system architecture. Teams must not deliver separate or disjointed diagrams. The target architecture must clearly satisfy the Performance quality attribute while addressing the specific load constraints of each physical and virtual execution nodes.

### 2.1 Need 1 Additional Design Requirement: Broker Architectural Pattern
Teams must present the refined and final version of the real-time processing architecture developed during labs and Assignment 2, incorporating the Broker Architectural Pattern. The deployment diagram must explicitly reflect the following Broker pattern participants:

* **Client & Client-Side Proxy:** Encapsulates the camera image capture and packaging, exposing interface calls, distributing responsibilities between the client and the client-side proxy, if required.
* **Central Broker Component:** Maintains the registry of active services and subscribers, provides server locator repositories, and routes invocation messages, decoupling mobile fleet components from central processing servers. Determine which variant is the most appropriate between direct- or forwarding-call.
* **Server-Side Proxy & Concrete Server:** Receives marshaled byte streams, unpacks image payload, dynamically manages the `./storage/<busId>/` filesystem hierarchy, and triggers corresponding image processing.
* **Publish-Subscribe Integration:** Maintains decoupling for reverse notifications (1-to-All broadcasts for `GENERALINTEREST` and 1-to-1 targeted alerts for `CRITICAL` events), showing how the Broker coordinates callback proxies.
* **MVC Integration:** Decoupling of Model, View and Controller parts for notified alert visualization in OCC's computers operators in real-time.

### 2.2 Need 2 Design Requirements: Horizontal Scaling & Distributed Processing
To process historical travel datagrams stored in multi-gigabyte datasets without bottlenecking the real-time streaming pipeline, the design must incorporate architectural patterns tailored for horizontal scaling and distributed processing (e.g., Master-Worker, MapReduce/Pipelined Data Processing). The specification must detail, among others:

* **Architectural Partitioning:** Clear structural separation between the Real-Time Stream Layer (Speed Layer) and the Historical Batch Processing Layer, avoiding disk I/O contention.
* **Master / Coordinator Node:** Decomposes monthly GPS logs and route geometry files into independent computation tasks (partitioned by line ID, route direction, temporal intervals, among others) and balances workload queues.
* **Worker Compute Cluster:** A horizontally scalable array of processing nodes executing concurrent speed calculation algorithms.
* **Parallel & Memory Architecture:** Flynn SIMD or MISD combined with appropriate storage structures UMA, NUMA, NORMA models must be evidenced and explained in comments in the deployment diagram.

### 2.3 Computing Node Processing Load
The deployment diagram must clearly expose the execution environment, assigned software artifacts and components, communication protocols, and estimated processing load for each processing node type.

---

## 3. Deliverable 2: Software Implementation & Empirical Evaluation
For the implementation phase, student teams are required to implement and experimentally evaluate **ONLY Need 1**. No implementation or coding is required for Need 2. The codebase developed in Assignment 2 must be extended to fully realize the Broker architectural pattern, ensuring consistency with the submitted deployment diagram.

### 3.1 Need 1 Implementation Scope & Code Requirements
Teams must demonstrate a functional, robust distributed system utilizing the Ice middleware, incorporating the following functional and structural mechanisms, in addition to those included in Assignment 2:

* **Slice Contracts Definition:** Formal interfaces defining image message structures for all interactions, including observer notification methods, MVC interactions, broker registry interfaces, and other patterns that the teams incorporate in their solutions.
* **Broker Service Locator:** Implementation of an intermediary broker component that dynamically registers server endpoints and resolves proxy references for software clients (whichever they are), eliminating hardcoded server IP addresses from the bus software clients.
* **Filesystem Hierarchy Creation:** Central server component must dynamically verify and generate local storage folders under `./storage/<busId>/`, archiving incoming images with chronological timestamps.
* **Decoupled Notification Routing:** Accurate broadcast of `'GENERALINTEREST from BUSID'` to all active bus software components observers, and targeted unicast of `'ACTION for BUSID'` exclusively to the originating vehicle upon `CRITICAL` event detection.
* **Dynamic Management:** Dynamic management of clients and servers attachment and de-attachment in the Broker registry, as clients and servers activate/deactivate at execution time.

### 3.2 Empirical Performance Evaluation Metrics
The software implementation must be benchmarked using automated workload generators simulating varying scales of concurrent bus connections (e.g., configurations with 10, 50, 100 simulated buses, deploying them in different processing nodes, considering their capacity in terms of number of cores). Teams must collect, plot, and analyze the four fundamental performance metrics detailed in the following Table:

| Performance Metric | Formal Operational Definition | Measurement Methodology |
| :--- | :--- | :--- |
| **Throughput** (messages/sec) | The volume of completed message transactions successfully ingested, stored, and acknowledged per unit of time. | Calculate total processed messages divided by test duration across multi-client concurrency sweeps. |
| **Critical Images Identification and Alert Notification Latency** (Milliseconds) | Elapsed wall-clock time from the initial client-side image transmission to full storage and alert notification (Round-Trip Time). | Timestamps recorded at client send vs. server processing and alert notification back to the client. |
| **Jitter** (Variance) | The statistical dispersion or standard deviation of packet delivery latency. | Calculate standard deviation of latency distributions across high concurrency. |
| **Success Rate** (Percentage) | The proportion of sent image messages successfully received, unpacked, persisted, and routed without corruption or loss. | `(Messages Successfully Archived / Total Messages Dispatched) * 100%` under peak burst stress tests.<br><br>`((# of GENERALINTEREST Notifications Received by all clients / # clients) / Total Messages tagged with GENERALINTEREST Dispatched by all buses) * 100%` under peak burst stress tests. |

---

## 4. Submission Package & Delivery Requirements
All project artifacts must be compiled into a single archive (ZIP format) named according to the course convention (`SENG350_FinalProject_GroupXX.zip`) and submitted on Brightspace by the final deadline. The submission package must include the following components:

* **Consolidated Technical Report (PDF):** A maximum 15-page formal report containing the architectural rationale, the integrated UML Deployment Diagram, detailed node load analysis, Broker pattern structural mapping, and the empirical performance benchmark analysis (including graphs for Throughput, Latency, Jitter, and Success Rate).
* **Source Code Repository & Build Automation:** Cleanly organized source code (Java) containing the Slice contracts (`.ice`), Broker, OCC Central Ingestion Server, Bus Simulator, and automated client test harness in the team GitLab space. Include clear README instructions for compiling and execution.
* **Raw Benchmark Datasets:** Plots of benchmarks in Excel and Exported CSV logs containing the raw execution timings, latency, and calculated throughput values supporting the empirical report figures.
```[cite: 1, 2, 3]