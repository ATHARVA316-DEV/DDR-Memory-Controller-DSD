# DDR4 Memory Controller (AXI4-Slave)

An AXI4-slave DDR4 memory controller implemented in Verilog with configurable **FCFS / FR-FCFS** scheduling, starvation prevention, per-bank DDR4 timing enforcement, initialization and refresh FSMs, and built-in performance counters.

Verified across **RTL**, **functional gate-level**, and **SDF-annotated gate-level** simulations in Cadence Xcelium (**32/32 checks passed, 0 errors**), and synthesized in **Cadence Genus (SAED 90 nm)** meeting **100 MHz** timing at **8.68 mW** and **0.40 mm²**.

![Status](https://img.shields.io/badge/verification-32%2F32%20PASS-brightgreen)
![Target](https://img.shields.io/badge/target-100%20MHz%20%7C%20SAED%2090nm-blue)
![Tools](https://img.shields.io/badge/flow-Cadence%20Xcelium%20%7C%20Genus-informational)
![License](https://img.shields.io/badge/license-Apache%202.0-lightgrey)

---

## Project Summary

<!-- Upload your summary image (e.g., into docs/ or drag-and-drop it in the GitHub editor) and replace the blockquote below with:
![DDR4 Memory Controller Summary](docs/summary.png)
-->

> **Summary image placeholder** — Upload your summary graphic/poster here (or commit it to `docs/summary.png`) and replace this line with `![DDR4 Memory Controller Summary](docs/summary.png)`.

---

## Key Features

- **AXI4 Slave Frontend:** 32-bit address, 64-bit data, 8-bit write strobe, 4-bit ID, `INCR` burst support, write buffer, read path, and response tracking.
- **DDR4-2400 Timing Model:** Modeled after `MT40A512M16-083` (17-17-17) parameters — `tRCD`, `tRP`, `tRAS`, `tRC`, `tRRD_S/L`, `tFAW`, `tWR`, `tWTR_S/L`, `tRTP`, `tRFC`, `tREFI`, `tMRD`, `tMOD`, `tZQINIT`, `tXPR`.
- **Scheduling & QoS:** Switchable FCFS / FR-FCFS command scheduling (`ddr_scheduler`) with configurable starvation threshold (default: 64) via control registers.
- **Bank & Timing Enforcement:** Open-page tracking across 8 banks (2 bank groups × 4 banks) with hardware timing guards (`ddr_bank_tracker`, `ddr_timing_guard`).
- **Lifecycle FSMs:** Automated DDR4 power-up initialization (`ddr_init_fsm`) and periodic refresh manager with urgent/postponed refresh handling (`ddr_refresh_manager`, max owed: 8, urgent: 4).
- **Observability:** Runtime-accessible control registers (`ddr_ctrl_regs`) and hardware performance counters (`ddr_perf_counters`) tracking row hits, misses, and conflicts.

---

## Architecture

All RTL modules live in [`ddr_cadence/rtl/ddr_controller.v`](ddr_cadence/rtl/ddr_controller.v) with top-level module `ddr_controller_top`.

```mermaid
flowchart LR
    AXI["AXI4 Master"] --> FE["ddr_axi_frontend\n(write path, read path,\nresponse tracker)"]
    FE --> FIFO["ddr_request_fifo"]
    FIFO --> MAP["ddr_addr_mapper"]
    MAP --> SCHED["ddr_scheduler\n(FCFS / FR-FCFS)"]
    BT["ddr_bank_tracker"] <--> SCHED
    TG["ddr_timing_guard"] --> ISS["ddr_command_issuer"]
    SCHED --> ISS
    INIT["ddr_init_fsm"] --> ISS
    REF["ddr_refresh_manager"] --> ISS
    ISS --> PHY["ddr_phy_if"]
    PHY --> DRAM["DDR4 DRAM"]
    REGS["ddr_ctrl_regs"] -.-> SCHED
    PERF["ddr_perf_counters"] -.-> REGS
```

| Module | Role |
|---|---|
| `ddr_controller_top` | Top-level wrapper connecting frontend, scheduler, FSMs, and PHY interface |
| `ddr_axi_frontend` | AXI4 slave interface coordinating address, data, and response channels |
| `ddr_write_path` / `ddr_read_path` | 64-bit write strobe buffering and read data return path |
| `ddr_response_tracker` | Tracks in-flight AXI write responses (`ID_WIDTH = 4`, `DEPTH = 2`) |
| `ddr_request_fifo` | Buffers decoded memory requests before scheduling |
| `ddr_addr_mapper` | Maps 32-bit addresses to `{row[15:0], bg[0], ba[1:0], col[9:0], byte[2:0]}` |
| `ddr_bank_tracker` | Maintains active row and open/closed state for 8 banks |
| `ddr_timing_guard` | Enforces DDR4 inter-command and bank/group timing constraints |
| `ddr_scheduler` | Implements FCFS / FR-FCFS arbitration with starvation control |
| `ddr_command_issuer` | Arbitrates between init, refresh, and normal traffic to issue DRAM commands |
| `ddr_init_fsm` | Executes reset, CKE, MRS, and ZQCL power-up initialization sequence |
| `ddr_refresh_manager` | Tracks `tREFI` intervals and triggers normal/urgent `REF` commands |
| `ddr_ctrl_regs` | Configuration registers (default scheduling policy and starvation limit) |
| `ddr_perf_counters` | Tracks row hits, row misses, and row conflicts |
| `ddr_phy_if` | Abstract PHY interface (1 64-bit beat per RD/WR) |

---

## Verification Results

Simulated with **Cadence Xcelium 22.09-s003** using [`ddr_cadence/tb/tb_ddr.v`](ddr_cadence/tb/tb_ddr.v). All runs completed at `27,435 ns` after initializing in `2,238` cycles (`DDR4_FAST_INIT` enabled).

| Stage | Checks | Errors | Model Errors | Sim Runtime | Log |
|---|---:|---:|---:|---:|---|
| RTL Simulation | 32 / 32 | 0 | 0 | 12 s | [`sim.log`](ddr_cadence/logs/sim.log) |
| Gate-Level (Functional) | 32 / 32 | 0 | 0 | 48 s | [`gls_functional.log`](ddr_cadence/evidence/gls_functional.log) |
| Gate-Level (SDF Back-Annotated) | 32 / 32 | 0 | 0 | 56 s | [`gls_sdf.log`](ddr_cadence/evidence/gls_sdf.log) |

**Test Scenarios & Counters**
- Single-beat write/read, 8-beat burst, row-conflict traffic, multi-bank access, and partial-strobe write
- Performance counters: **34 row hits**, **2 misses**, **4 conflicts**
- DRAM commands issued: **ACT 6**, **RD 24**, **WR 16**, **PRE 4**, **REF 0**

---

## Synthesis Results (SAED 90 nm)

Synthesized with **Cadence Genus 21.14-s082_1** targeting `saed90nm_typ` (`_nominal_`, balanced tree) at a **10 ns (100 MHz)** clock period.

### Quality of Results

| Metric | Value |
|---|---|
| Target Frequency / Period | 100 MHz (10,000 ps) |
| Critical Path Slack (Setup) | **0.0 ps (MET)** (`200 ps` uncertainty, `69 ps` setup) |
| Total Negative Slack (TNS) / Violating Paths | **0.0 ps / 0** |
| Total Cell Area | **404,381.49 µm² (~0.40 mm²)** |
| Total Leaf Instances | **32,395** (4,508 sequential · 27,887 combinational) |
| Total Power | **8.68 mW** (`8.68236e-3 W`) |

### Power Breakdown

| Component | Power (mW) | Share |
|---|---:|---:|
| Internal | 4.59 | 52.84% |
| Switching | 2.27 | 26.09% |
| Leakage | 1.83 | 21.07% |
| **Total** | **8.68** | **100.00%** |

> Logic accounts for **7.06 mW (81.32%)** and registers account for **1.62 mW (18.68%)**. Full reports are in [`ddr_cadence/reports/`](ddr_cadence/reports/).

### Cell Area by Hierarchy

| Instance | Cells | Area (µm²) |
|---|---:|---:|
| `ddr_controller_top` (total) | 32,395 | 404,381.49 |
| ↳ `u_front` (`ddr_axi_frontend`) | 2,452 | 61,057.84 |
| ↳ `u_perf` (`ddr_perf_counters`) | 2,032 | 34,193.20 |
| ↳ `u_regs` (`ddr_ctrl_regs`) | 467 | 6,743.35 |
| ↳ `u_ref` (`ddr_refresh_manager`) | 276 | 5,662.31 |
| ↳ `u_rpath` (`ddr_read_path`) | 69 | 2,601.68 |

---

## Repository Structure

```text
DDR-Memory-Controller-DSD/
├── ddr_cadence/
│   ├── rtl/ddr_controller.v      # Full RTL design (16 modules)
│   ├── tb/tb_ddr.v               # Self-checking testbench + DRAM timing model
│   ├── syn/                      # Genus TCL scripts and SDC constraints (10 ns)
│   ├── scripts/                  # SimVision probe scripts, filelist, Python checks
│   ├── reports/                  # Genus area, timing, power, gates, QoR reports
│   ├── outputs/                  # Synthesized netlist (.v), SDC, and SDF
│   ├── logs/                     # Xcelium and Genus run logs
│   ├── evidence/                 # GLS logs and waveform/tool screenshots
│   ├── Makefile                  # Make targets for sim, syn, gls, cov, clean
│   └── run_*.sh / setup.*        # Convenience shell scripts for Cadence flow
├── LICENSE
└── README.md
```

---

## How to Run (Cadence Flow)

Run commands from inside `ddr_cadence/` with Cadence tools (`xrun`, `simvision`, `genus`, `imc`) on your `PATH`.

```bash
cd ddr_cadence

# 1. Locate SAED 90nm library (.lib and .v), edit setup.sh (or setup.csh), and source it
./find_saed.sh
source setup.sh

# 2. RTL simulation (SimVision GUI: ./run_gui.sh)
./run_sim.sh

# 3. Synthesis with Genus + SAED 90nm (GUI: ./run_syn_gui.sh)
./run_syn.sh

# 4. Gate-level simulation (functional or with SDF delays; GUI: ./run_gls_gui.sh)
./run_gls.sh
./run_gls.sh sdf

# 5. Optional code coverage report
./run_cov.sh
```

Equivalent `make` targets: `make sim`, `gui`, `syn`, `syn_gui`, `gls`, `gls_sdf`, `cov`, `clean`.

To run the standalone Python RTL sanity checks:

```bash
python3 scripts/check/check_rtl.py rtl/ddr_controller.v tb/tb_ddr.v
```

---

## Notes

- **Fast initialization:** `DDR4_FAST_INIT` is defined in `rtl/ddr_controller.v` to shorten the power-up wait to 200 / 500 cycles so RTL and GLS runs finish quickly. Comment it out for full 200 µs / 500 µs timing.
- **Mode registers & clock:** `DDR4_MR0`–`DDR4_MR6` are currently zeroed placeholders; timing constants use DDR4-2400 `tCK` counts while synthesis targets a 10 ns (100 MHz) clock in SAED 90 nm.
- **Ignored artifacts:** Large generated files (`*.vcd`, `*.shm/`, `xcelium.d/`, `fv/`, `*.sdf.X`) are excluded via [`.gitignore`](.gitignore) to keep the repository lightweight.

## License

Licensed under the [Apache License 2.0](LICENSE).
