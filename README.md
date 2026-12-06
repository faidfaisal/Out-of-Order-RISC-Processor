# Out-of-Order RISC Processor with 2-Way Set-Associative Cache

[![CI](https://github.com/faidfaisal/out-of-order-risc-processor/actions/workflows/ci.yml/badge.svg)](https://github.com/faidfaisal/out-of-order-risc-processor/actions/workflows/ci.yml)
![Language](https://img.shields.io/badge/RTL-SystemVerilog-1f6feb)
![Simulator](https://img.shields.io/badge/sim-Verilator%205-2ea043)
![Tools](https://img.shields.io/badge/tools-Vivado-orange)
![License](https://img.shields.io/badge/license-MIT-lightgrey)

A pipelined, out-of-order RISC processor written in SystemVerilog. It implements the **Tomasulo
algorithm with a reorder buffer**: register renaming, reservation stations, dynamic scheduling,
a common data bus, in-order retirement with precise branch-mispredict recovery, and a
**2-way set-associative L1 data cache** with LRU replacement and a write-back miss-handling FSM.

The design is verified by **lock-step co-simulation against a golden instruction-set model**:
every retired instruction (PC, destination register, value, store address/data) is compared, and
data memory is compared after the cache is flushed at the end of each run. Programs come from a
benchmark suite and a constrained-random program generator.

<p align="center">
  <img src="docs/images/block_diagram.svg" alt="Block diagram" width="100%">
</p>

---

## Contents

- [Highlights](#highlights)
- [Microarchitecture](#microarchitecture)
- [Data cache](#data-cache)
- [Instruction set](#instruction-set)
- [Verification](#verification)
- [Results](#results)
- [Getting started](#getting-started)
- [Repository layout](#repository-layout)
- [Design decisions and limitations](#design-decisions-and-limitations)

---

## Highlights

**At a glance:** 218/218 co-simulations pass against the golden model (432,088 retired
instructions compared). Out-of-order issue is up to **1.41x** faster than in-order issue on the
same hardware (`matmul`), sustains **0.99 IPC** of a 1.0 single-issue maximum on `ilp_mix`, and
the cache sweep takes `matmul`'s hit rate from 37.7% to 97.5% as capacity grows from 128 B to 2 KiB.

| | |
|---|---|
| **Out-of-order engine** | Tomasulo with a 16-entry reorder buffer; ROB-tag register renaming via a 32-entry register alias table |
| **Scheduling** | Reservation stations (4 ALU, 2 MUL) with same-cycle wakeup + select and oldest-ready-first issue |
| **Execution units** | 1-cycle ALU with branch resolution, 4-cycle RV32M multiplier, load/store unit with an 8-entry load/store queue |
| **Writeback** | Single common data bus with fixed-priority arbitration; the CDB is also bypassed into rename |
| **Retirement** | In-order commit to the architectural register file; stores write memory only at commit |
| **Recovery** | Precise: a mispredicted branch/jump flushes the machine when it reaches the ROB head and redirects fetch |
| **Branch prediction** | Static, in the fetch stage: JAL always taken, BTFN (backward taken / forward not taken) for branches |
| **L1 D-cache** | 2-way set-associative, LRU, write-back / write-allocate, 1-cycle hit, dirty-victim write-back, flush port |
| **Baseline for comparison** | One parameter (`IN_ORDER_ISSUE=1`) restricts issue to program order on the same hardware |
| **Verification** | Golden-ISS co-simulation, constrained-random programs, a self-checking cache unit testbench, a second independent ISA model to cross-check the golden model, and CI on every push |

---

## Microarchitecture

### Parameters

| Structure | Default | Where |
|---|---|---|
| Reorder buffer | 16 entries | `ROB_DEPTH` in [`core_pkg.sv`](rtl/core_pkg.sv) |
| ALU reservation station | 4 entries | `RS_ALU_DEPTH` |
| MUL reservation station | 2 entries | `RS_MUL_DEPTH` |
| Load/store queue | 8 entries | `LSQ_DEPTH` |
| Multiplier latency | 4 cycles | `MUL_LATENCY` |
| D-cache | 16 sets x 2 ways x 16 B = 512 B | `DC_SETS`, `LINE_WORDS` |
| Main memory | 64 KiB, 10-cycle line access | `MEM_WORDS`, `MEM_LATENCY` |
| Instruction memory | 16 KiB ROM, 1-cycle | `IMEM_WORDS` |

### Pipeline

```
 Fetch â”€â–¶ IF/ID â”€â–¶ Decode â”€â–¶ Rename/Dispatch â”€â–¶ RS / LSQ â”€â–¶ Execute â”€â–¶ CDB â”€â–¶ ROB â”€â–¶ Commit
   â–²                              â”‚                                               â”‚
   â””â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€ redirect on mispredict (flush at commit) â—€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”˜
```

1. **Fetch** ([`fetch.sv`](rtl/fetch.sv)) reads one instruction per cycle. A pre-decoder predicts
   JAL as taken and conditional branches with BTFN, so loops cost no bubbles. Fetch stops after an
   `ECALL` until a redirect, so it never runs past the end of a program on the correct path.
2. **Decode** ([`decoder.sv`](rtl/decoder.sv)) turns each instruction into a micro-op: functional
   unit class, ALU operation, operand sources (register, PC or immediate) and destination.
3. **Rename / dispatch** ([`core_top.sv`](rtl/core_top.sv), [`rat.sv`](rtl/rat.sv)). Each source
   operand is looked up in the register alias table. If the newest producer has retired, the value
   comes from the architectural register file; if it has finished but not retired, the value comes
   from its ROB entry; if it is being broadcast on the CDB this cycle, the value is bypassed;
   otherwise the operand waits on the producer's ROB tag. The destination is renamed to the newly
   allocated ROB entry. Dispatch stalls (and is counted) when the ROB, the target reservation
   station or the LSQ is full.
4. **Issue** ([`reservation_station.sv`](rtl/reservation_station.sv)). Waiting operands compare
   their tag with the CDB every cycle. Wakeup and select happen in the same cycle, so dependent
   single-cycle operations issue back to back. Among ready entries the oldest (by distance from the
   ROB head) is chosen.
5. **Execute**. The ALU ([`alu_unit.sv`](rtl/alu_unit.sv)) also resolves branches and jumps and
   flags mispredictions with the correct target. The multiplier
   ([`mul_unit.sv`](rtl/mul_unit.sv)) is multi-cycle. Each unit keeps its result in an output
   register until it wins the bus.
6. **Writeback** ([`cdb_arbiter.sv`](rtl/cdb_arbiter.sv)). One result per cycle is broadcast with
   priority LSU > MUL > ALU; the broadcast marks the ROB entry done and wakes up consumers.
7. **Commit** ([`rob.sv`](rtl/rob.sv)). The ROB head retires when done: the value is written to
   the architectural register file and the RAT mapping is cleared if it still points to this entry.
   A store retires only after the LSQ has written it into the cache. A mispredicted control
   instruction retires, then flushes every younger instruction and redirects fetch. Because
   recovery happens at the head, the architectural register file is exactly the correct state and
   the RAT is simply cleared; no checkpoints are needed.

### Memory ordering ([`lsq.sv`](rtl/lsq.sv))

Loads and stores enter the LSQ in program order and snoop the CDB for their base address and store
data. Memory is accessed only from the queue head:

- a **load** at the head reads the cache as soon as its address is known, even though it is still
  speculative, and broadcasts its result on the CDB;
- a **store** tells the ROB it is ready once its address and data are known, and writes the cache
  only when it is the oldest instruction in the machine.

A load therefore never passes an older store, so no memory-ordering violation can occur and no
store-to-load forwarding is needed. ALU and multiply work still runs out of order around
outstanding memory operations. If a flush arrives while a load miss is in flight, the LSQ drains
the cache response and discards it so the cache handshake stays consistent.

---

## Data cache

<p align="center">
  <img src="docs/images/dcache.svg" alt="D-cache organisation and FSM" width="90%">
</p>

[`dcache.sv`](rtl/dcache.sv) is a blocking, 2-way set-associative cache with one LRU bit per set.

- **Lookup**: the request is registered, both ways are tag-compared in parallel, and a hit responds
  in the next cycle. A write hit updates the word and sets the dirty bit.
- **Replacement**: an invalid way is used first; otherwise the LRU way is evicted. Every hit or
  fill updates the LRU bit to point at the other way.
- **Miss handling**: if the victim is dirty its line is written back first, then the requested
  line is fetched, installed clean, and the lookup is replayed (now a guaranteed hit).
- **Flush**: `flush_req` walks every set and way and writes back dirty lines; the testbench uses
  it so main memory can be compared word-for-word with the golden model.
- Hit, miss and write-back counters are exported for the performance reports.

---

## Instruction set

A RISC-V RV32I subset plus the RV32M multiplies, using the standard encodings (so programs can be
written with ordinary RISC-V assembly):

| Class | Instructions |
|---|---|
| Arithmetic / logic | `add sub and or xor sll srl sra slt sltu` and the immediate forms `addi andi ori xori slli srli srai slti sltiu` |
| Upper immediate | `lui auipc` |
| Multiply | `mul mulh mulhsu mulhu` |
| Memory | `lw sw` (word aligned) |
| Control | `beq bne blt bge bltu bgeu jal jalr` |
| System | `ecall` / `ebreak` (halt) |

Byte/half-word memory operations, division and CSRs are not implemented and decode to NOPs.

---

## Verification

```mermaid
flowchart LR
    A[Benchmarks<br/>sw/bench/*.s] --> C[rvasm.py<br/>assembler]
    B[gen_random.py<br/>constrained-random] --> C
    C -->|imem/dmem hex| D[Verilator RTL<br/>soc_top]
    C -->|imem/dmem hex| E[Golden ISS<br/>iss.h]
    D -->|every retirement| F{compare PC, rd,<br/>value, store}
    E -->|step| F
    D -->|flush D-cache,<br/>dump memory| G{compare all<br/>data memory}
    E --> G
    F --> H[pass / fail + perf JSON]
    G --> H
    E2[pyiss.py<br/>independent model] -. cross-checks .-> E
```

| Layer | What it checks | Command |
|---|---|---|
| D-cache unit test ([`tb_dcache.sv`](tb/sv/tb_dcache.sv)) | Directed tests for cold misses, two conflicting lines coexisting, LRU victim choice, dirty write-back, then 20,000 random reads/writes against a shadow memory and a flush-and-compare of the backing store | `make test-cache` |
| Golden-model self-check ([`iss_diff.py`](scripts/iss_diff.py)) | The C++ golden model against a separately written Python ISA model on every benchmark and 50 random programs, and benchmark results against hand-computed answers | `make iss-check` |
| Co-simulation ([`tb_soc.cpp`](tb/cpp/tb_soc.cpp)) | Every retired instruction against the golden ISS, final data memory after a cache flush, deadlock (no retirement for 20k cycles) and timeout | `make sim PROG=matmul` |
| Regression ([`run_regression.py`](scripts/run_regression.py)) | All benchmarks plus N constrained-random programs, on both the out-of-order and in-order-issue builds | `make regress SEEDS=100` |

The random generator ([`gen_random.py`](scripts/gen_random.py)) mixes ALU and multiply operations
over 27 registers, loads and stores at fixed and **data-dependent addresses**, randomly-conditioned
forward branches, calls to leaf functions (return mispredicts) and an outer loop. That combination
exercises renaming under heavy register reuse, wakeup races on the CDB, flushes with loads in
flight, and cache evictions with dirty data.

**Current status:** all 218 co-simulations pass (9 benchmarks and 100 random programs, on both
the out-of-order and in-order builds), covering 432,088 retired instructions with zero mismatches.
The cache unit test and the golden-model self-check also pass in CI. The assembler and both ISA
models were additionally checked against hand-computed benchmark answers.

---

## Results

### Workload characterisation (golden model)

Dynamic instruction mix of each benchmark, measured on the golden ISS.

| Benchmark | Instructions | ALU | MUL | Loads | Stores | Control | What it stresses |
|---|---:|---:|---:|---:|---:|---:|---|
| `vector_sum` | 2,314 | 61% | 0% | 11% | 11% | 17% | streaming loads, loop-carried add |
| `memcpy` | 10,382 | 64% | 5% | 10% | 10% | 11% | store bandwidth, dirty write-backs |
| `matmul` | 18,084 | 55% | 12% | 19% | 2% | 11% | multiplies overlapping loads |
| `bubble_sort` | 16,730 | 35% | 1% | 25% | 13% | 26% | data-dependent branches, mispredict recovery |
| `fib_recursive` | 30,331 | 37% | 0% | 16% | 16% | 32% | JAL/JALR, stack traffic, return mispredicts |
| `ilp_mix` | 2,813 | 79% | 14% | 0% | 0% | 7% | independent ALU work around a multiply chain |
| `dep_chain` | 2,404 | 87% | 0% | 0% | 0% | 12% | serial dependencies (no ILP to extract) |
| `pointer_chase` | 13,738 | 35% | 3% | 6% | 1% | 55% | dependent loads (memory-latency bound) |
| `cache_conflict` | 1,287 | 50% | 0% | 25% | 15% | 10% | 2-way coexistence, then LRU thrashing |

### RTL results

<!-- RESULTS:BEGIN -->
_Generated by `make results` on 2026-12-06 with Verilator 5.020 2024-01-01 rev (Debian 5.020-1). Every run below was co-simulated against the golden ISS (per-instruction compare + final memory compare)._

### Verification summary

| Suite | Configuration | Programs | Passed |
|---|---|---:|---:|
| Benchmarks | ooo | 9 | 9 |
| Benchmarks | inorder | 9 | 9 |
| Constrained-random | ooo | 100 | 100 |
| Constrained-random | inorder | 100 | 100 |

**218/218 co-simulations passed, 432,088 retired instructions checked against the golden model.**

### Performance: out-of-order vs in-order issue

| Benchmark | Instr. | OoO cycles | OoO IPC | In-order cycles | In-order IPC | Speedup |
|---|---:|---:|---:|---:|---:|---:|
| `bubble_sort` | 16,730 | 26,122 | 0.640 | 25,574 | 0.654 | **0.98x** |
| `cache_conflict` | 1,287 | 6,526 | 0.197 | 6,777 | 0.190 | **1.04x** |
| `dep_chain` | 2,404 | 2,410 | 0.998 | 2,410 | 0.998 | **1.00x** |
| `fib_recursive` | 30,331 | 60,821 | 0.499 | 60,821 | 0.499 | **1.00x** |
| `ilp_mix` | 2,813 | 2,830 | 0.994 | 3,824 | 0.736 | **1.35x** |
| `matmul` | 18,084 | 26,420 | 0.684 | 37,343 | 0.484 | **1.41x** |
| `memcpy` | 10,382 | 21,789 | 0.476 | 21,789 | 0.476 | **1.00x** |
| `pointer_chase` | 13,738 | 25,008 | 0.549 | 25,968 | 0.529 | **1.04x** |
| `vector_sum` | 2,314 | 4,762 | 0.486 | 5,268 | 0.439 | **1.11x** |

Geometric-mean speedup of out-of-order over in-order issue: **1.09x**.

![IPC comparison](docs/images/ipc_comparison.png)

![Speedup](docs/images/speedup.png)

### Microarchitectural statistics (out-of-order configuration)

| Benchmark | Branches | Mispredict rate | D$ accesses | D$ hit rate | Write-backs | ROB-full stalls | RS-full stalls | LSQ-full stalls | CDB conflicts |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `bubble_sort` | 4,329 | 24.1% | 6,547 | 99.7% | 16 | 983 | 0 | 0 | 956 |
| `cache_conflict` | 128 | 1.6% | 517 | 62.7% | 192 | 64 | 5,149 | 0 | 127 |
| `dep_chain` | 300 | 0.3% | 0 | 0.0% | 0 | 0 | 0 | 0 | 0 |
| `fib_recursive` | 9,579 | 50.0% | 9,576 | 99.9% | 12 | 616 | 0 | 0 | 3,192 |
| `ilp_mix` | 200 | 0.5% | 0 | 0.0% | 0 | 0 | 0 | 0 | 401 |
| `matmul` | 2,040 | 8.3% | 4,291 | 86.8% | 108 | 5,929 | 79 | 0 | 4,501 |
| `memcpy` | 1,152 | 0.3% | 2,049 | 75.0% | 256 | 3,320 | 2,360 | 5,690 | 0 |
| `pointer_chase` | 7,612 | 3.8% | 964 | 37.7% | 120 | 7,935 | 670 | 0 | 3 |
| `vector_sum` | 384 | 0.5% | 513 | 74.9% | 64 | 1,460 | 959 | 0 | 128 |

### D-cache capacity sweep (2-way, LRU, 16 B lines)

| Benchmark | 128 B | 256 B | 512 B | 1024 B | 2048 B |
|---|---:|---:|---:|---:|---:|
| `fib_recursive` | 99.6% | 99.9% | 99.9% | 99.9% | 99.9% |
| `matmul` | 37.7% | 62.9% | 86.8% | 95.2% | 97.5% |
| `memcpy` | 75.0% | 75.0% | 75.0% | 75.0% | 81.3% |
| `pointer_chase` | 37.7% | 37.7% | 37.7% | 40.1% | 76.2% |
| `vector_sum` | 74.9% | 74.9% | 74.9% | 87.3% | 87.3% |

![Cache sweep](docs/images/cache_sweep.png)

<!-- RESULTS:END -->

### What the results show

- **Out-of-order issue pays off where there is independent work around long-latency operations.**
  `matmul` (1.41x, IPC 0.48 to 0.68) and `ilp_mix` (1.35x) overlap ALU work and loads with the
  4-cycle multiplier. `ilp_mix` reaches 0.994 IPC, essentially the 1.0 ceiling of a single-issue
  machine.
- **The scheduler sustains back-to-back dependent operations.** `dep_chain` is a fully serial chain
  and still runs at 0.998 IPC in both builds. Same-cycle wakeup and select means a dependent
  single-cycle op issues in the cycle after its producer, with no bubble.
- **The front end and the memory system cap the rest.** `fib_recursive` mispredicts 50% of its
  control instructions, because every `ret` (JALR) is predicted fall-through and recovered at
  commit. `memcpy` is bound by the blocking cache and by stores writing one at a time at commit:
  5,690 dispatch stalls on a full LSQ and the same cycle count in both builds.
- **`bubble_sort` is slightly slower out of order (0.98x).** With a 24% mispredict rate, the
  out-of-order build runs further down wrong paths before each flush. The likely cost is wrong-path
  loads occupying the blocking cache, which the LSQ must drain before useful work resumes.
- **The cache behaves exactly as designed on `cache_conflict`.** In phase 1, two lines in one set
  coexist in the two ways and only the two cold accesses miss. In phase 2, three lines rotate
  through the set, LRU evicts the line needed next, and every eviction writes back a dirty line:
  192 write-backs.
- **Capacity matters most for `matmul`.** Its three matrices total about 1.7 KB, and the hit rate
  climbs from 37.7% at 128 B to 97.5% at 2 KiB. `pointer_chase` only improves at 2 KiB, once a
  large part of its 5 KB scattered list fits.

These point directly at the next improvements: a return-address stack (for `fib_recursive`),
branch-time recovery and a dynamic predictor (for `bubble_sort`), and a non-blocking cache with a
post-commit store buffer (for `memcpy`).


---

## Getting started

### Prerequisites

| Tool | Version | Used for |
|---|---|---|
| [Verilator](https://verilator.org) | 5.0 or newer | RTL simulation (`--timing` for the cache testbench) |
| g++ / make | C++17 | harness and golden model |
| Python 3 + matplotlib | 3.8+ | assembler, generators, plots |
| Vivado (optional) | 2022.1+ | xsim waveforms, synthesis |

```bash
# Ubuntu 24.04
sudo apt-get install verilator g++ make python3-matplotlib
# macOS
brew install verilator python && pip3 install matplotlib
```

### Commands

```bash
make                         # build the out-of-order model
make test                    # cache unit test + golden-model check + full regression
make results                 # regression + cache sweep + plots + README tables
make sim PROG=matmul         # one benchmark, out-of-order build
make sim PROG=matmul CONFIG=inorder
make sim PROG=fib_recursive TRACE_COMMITS=1   # print every retired instruction
make wave PROG=bubble_sort   # VCD in build/wave.vcd (GTKWave)
make lint
```

Example `make sim` output format:

```
==================================================
 matmul       [ooo]  PASS
 cycles       : ...
 instructions : ... (golden ...)
 IPC          : ...
 branches     : ...  mispredicted ... (...%)
 D-cache      : ... hits, ... misses (...% hit), ... write-backs
 stalls       : rob_full=... rs_full=... lsq_full=... cdb_conflicts=...
==================================================
```

### Running your own program

```bash
python3 scripts/rvasm.py my_prog.s -o build/my_prog --listing
./build/ooo/Vsoc_top --imem build/my_prog.imem.hex --dmem build/my_prog.dmem.hex --trace-commits
```

Programs start at address 0, use `.text` / `.data` sections (separate instruction and data
memories, both starting at 0) and end with `ecall`. The assembler supports the common pseudo-
instructions (`li la mv j call ret beqz bnez bgt ble nop halt ...`).

### Vivado

```bash
make sw                                          # assemble the benchmarks
vivado -mode batch -source fpga/create_project.tcl
```

This creates `vivado/ooo_risc.xpr` with `core_top` as the synthesis top and
[`tb_soc.sv`](tb/sv/tb_soc.sv) as the simulation top (pass `+IMEM=` / `+DMEM=` with
`-testplusarg`; add `+TRACE` to print retirements).

---

## Repository layout

```
.
â”œâ”€â”€ rtl/
â”‚   â”œâ”€â”€ core_pkg.sv             parameters, micro-op / RS / LSQ / CDB types
â”‚   â”œâ”€â”€ fetch.sv                PC, instruction ROM, static predictor, IF/ID
â”‚   â”œâ”€â”€ decoder.sv              RV32IM-subset decoder
â”‚   â”œâ”€â”€ rat.sv                  register alias table
â”‚   â”œâ”€â”€ regfile.sv              architectural register file
â”‚   â”œâ”€â”€ rob.sv                  reorder buffer, commit, flush, oldest-unissued tracking
â”‚   â”œâ”€â”€ reservation_station.sv  wakeup / select, oldest-ready-first
â”‚   â”œâ”€â”€ alu_unit.sv             ALU + branch resolution
â”‚   â”œâ”€â”€ mul_unit.sv             multi-cycle multiplier
â”‚   â”œâ”€â”€ lsq.sv                  load/store queue + LSU
â”‚   â”œâ”€â”€ cdb_arbiter.sv          common data bus arbitration
â”‚   â”œâ”€â”€ dcache.sv               2-way set-associative L1 D-cache
â”‚   â”œâ”€â”€ main_memory.sv          fixed-latency backing memory
â”‚   â”œâ”€â”€ core_top.sv             core integration, rename/dispatch, perf counters
â”‚   â””â”€â”€ soc_top.sv              core + cache + memory
â”œâ”€â”€ tb/
â”‚   â”œâ”€â”€ cpp/tb_soc.cpp          Verilator co-simulation harness
â”‚   â”œâ”€â”€ cpp/iss.h               golden instruction-set simulator
â”‚   â”œâ”€â”€ cpp/iss_main.cpp        standalone ISS runner
â”‚   â”œâ”€â”€ sv/tb_dcache.sv         self-checking cache testbench
â”‚   â””â”€â”€ sv/tb_soc.sv            SystemVerilog system testbench (xsim / GUI)
â”œâ”€â”€ sw/bench/                   benchmark programs (assembly)
â”œâ”€â”€ scripts/
â”‚   â”œâ”€â”€ rvasm.py                two-pass assembler
â”‚   â”œâ”€â”€ gen_random.py           constrained-random program generator
â”‚   â”œâ”€â”€ pyiss.py                independent Python ISA model
â”‚   â”œâ”€â”€ iss_diff.py             golden-model self-check
â”‚   â”œâ”€â”€ expected.py             reference answers for the benchmarks
â”‚   â”œâ”€â”€ run_regression.py       regression runner -> results/results.json
â”‚   â”œâ”€â”€ make_plots.py           figures -> docs/images/
â”‚   â””â”€â”€ update_readme.py        results tables -> README.md
â”œâ”€â”€ fpga/create_project.tcl     Vivado project
â”œâ”€â”€ docs/                       architecture notes and diagrams
â””â”€â”€ .github/workflows/ci.yml    lint, unit test, regression, results on every push
```

---

## Design decisions and limitations

- **ROB-based renaming** keeps speculative values in the ROB rather than a physical register file.
  It is the classic Tomasulo + ROB organisation and makes recovery simple, at the cost of reading
  operands from the ROB at dispatch.
- **Recovery at commit** gives a precise state with no RAT checkpoints, but the mispredict penalty
  includes the time the branch waits to reach the head. Branch-time recovery with RAT snapshots is
  the natural next step.
- **Conservative memory disambiguation** (memory accessed only from the LSQ head) cannot violate
  ordering. Loads cannot bypass older stores; adding address-based disambiguation with
  store-to-load forwarding would raise IPC on memory-heavy code.
- **Single-issue, single CDB**: at most one instruction dispatches and one result broadcasts per
  cycle, so IPC is bounded by 1.0. The structures are parameterised to make widening practical.
- **Static prediction**: JALR returns always mispredict. A return-address stack and a BHT/BTB are
  planned.
- **Blocking cache**: one outstanding miss. A non-blocking cache with MSHRs would let independent
  loads overlap misses.

See [`docs/architecture.md`](docs/architecture.md) for signal-level detail.

---

## Author

**Faid Faisal**, B.E. Computer Engineering, Stony Brook University.
FPGA / ASIC design, hardware acceleration and energy-efficient computer architecture.
[github.com/faidfaisal](https://github.com/faidfaisal)

Licensed under the [MIT License](LICENSE).

